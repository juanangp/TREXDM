// Summary of the runs of alphas of TREX-DM (LowGainChain.sh, as AlphaCAMM
// analysis/datasets/DataChainSummary.C): for each run and plane (Dataset_Alphas<run>_Plane<plane>.root of
// DataSet.yaml), the alphas, the main tracks of the line analysis with the cuts of the plot fiducial of
// AlphaPlots.yaml (its default parameters: origin inside the centred square of half side 110 mm, energy over
// 1000 ADC, largest amplitude of the strips over 800 ADC, |X/Y energy balance| below 0.5, fewer than 200
// strips with signal), split by their direction along the drift as its cuts towardsReadout and
// towardsCathode (tckLineAna_Downwards, its sign changed for plane 1):
//   - towards the readout: the origin farther from the readout than the end, e.g. an alpha from the cathode;
//   - towards the cathode: e.g. from the mesh;
// the tracks with an unknown direction (0) in neither. A table (runs: plane, tag, files, start, length,
// events, alphas of each direction with their rate and statistical error, the median energy and length of
// the alphas with their width (q3 - q1) / q2) and AlphaSummary.pdf, with
//   1. the rate of each run, each direction, and the median energy and length of its alphas (bars from the
//      first to the third quartile: the gain and the reconstruction of each run);
//   2. the energy spectra of each direction (rate per bin, a colour per run);
//   3. the rate against time of each direction (a colour per run);
//   4. the median energy of the alphas against time (bars from the first to the third quartile; bins of
//      page 3 with at least kMinBinAlphas alphas): the gain along each run;
//   5. a page per run: the origins of the alphas of each direction (with the fiducial square), their
//      energy, length and angle, and the length against the energy.
// The runs shorter than kMinHours or without alphas are only in the table (a run of minutes with a few
// alphas would set the scale of the rates). The legends of the runs (pages 2 to 4) only up to kMaxLegend
// runs (the table and the pages of the runs name them). Launched in the folder of the datasets
// (<output dir>/datasets of LowGainChain.sh), all the runs of the folder:
//   restRoot -l -b -q -e '.x <TREXDM>/analysis/lowgain/AlphaSummary.C'
// or the folder of the datasets and the samples (Alphas<run>_Plane<plane>, separated by spaces) as arguments:
//   restRoot -l -b -q -e '.x <TREXDM>/analysis/lowgain/AlphaSummary.C(".", "Alphas1004_Plane0")'
// Interpreted (no ACLiC: no library written beside the macro, in the repository). The rates are per hour,
// over the time of the runs (the sum of the lengths of their files). A dataset without the X/Y energy
// balance (made before it was added to RawToAlphas.yaml) is read without that cut (the table says it).

#include <ROOT/RDataFrame.hxx>
#include <TAxis.h>
#include <TBox.h>
#include <TCanvas.h>
#include <TGraphAsymmErrors.h>
#include <TGraphErrors.h>
#include <TH1D.h>
#include <TH2D.h>
#include <TLatex.h>
#include <TLegend.h>
#include <TList.h>
#include <TMath.h>
#include <TPad.h>
#include <TRestDataSet.h>
#include <TStyle.h>
#include <TSystemDirectory.h>
#include <TSystemFile.h>

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdio>
#include <ctime>
#include <memory>
#include <regex>
#include <sstream>
#include <string>
#include <utility>
#include <vector>

namespace {

// The alphas: the cut fiducial of AlphaPlots.yaml with its default parameters (change them together)
constexpr double kFiducialHalfSide = 110;  // mm
constexpr double kMinEnergy = 1000;        // ADC
constexpr double kMinAmplitude = 800;      // ADC, the largest amplitude of the strips of the event
constexpr double kMaxEnergyBalance = 0.5;  // |E_X - E_Y| / (E_X + E_Y) of the main track
constexpr double kMaxSignals = 200;        // strips with signal
const std::string kBalanceColumn = "trackAnalysis_EnergyBalance_XZ_YZ";
// The directions: tckLineAna_Downwards > 0 towards the readout in plane 0, towards the cathode in plane 1
const std::array<const char*, 2> kDirections = {"Towards the readout", "Towards the cathode"};
const std::array<const char*, 2> kDirectionNames = {"towardsReadout", "towardsCathode"};
// The histograms, as AlphaPlots.yaml (maxEnergy, maxLength)
constexpr int kEnergyBins = 100;
constexpr double kEnergyMax = 1e6;  // ADC
constexpr int kLengthBins = 100;
constexpr double kLengthMax = 100;  // mm
constexpr int kAngleBins = 50;
constexpr double kHalfSize = 129.6;  // mm, the readout (a square of 245.8 mm) and a margin
constexpr int kHitmapBins = 108;     // 2.4 mm
// The rate against time: about kTimeBins bins per run, at least an hour each
constexpr int kTimeBins = 20;
constexpr int kMinBinAlphas = 10;  // alphas in a bin in time for its median energy (page 4)
// The runs in the plots: at least kMinHours long, with alphas
constexpr double kMinHours = 1;
// Legends of the runs only up to this number of runs, and the labels of the runs vertical above it
constexpr size_t kMaxLegend = 20;
const std::vector<int> kColors = {kRed + 1, kBlue + 1, kGreen + 2, kMagenta + 1, kOrange + 7, kCyan + 2,
                                  kViolet + 1, kGray + 2, kYellow + 3, kPink + 1};

int Color(size_t i) { return kColors[i % kColors.size()]; }

std::string Alphas(bool balance) {
    std::string cut = Form(
        "abs(tckLineAna_OriginX) < %g && abs(tckLineAna_OriginY) < %g && tckLineAna_Energy > %g && "
        "rawAna_MaxPeakAmplitude > %g && rawAna_NGoodSignals < %g",
        kFiducialHalfSide, kFiducialHalfSide, kMinEnergy, kMinAmplitude, kMaxSignals);
    if (balance) cut += Form(" && abs(%s) < %g", kBalanceColumn.c_str(), kMaxEnergyBalance);
    return cut;
}

// The cut of a direction in a plane
std::string DirectionCut(size_t direction, int plane) {
    return Form("%d * tckLineAna_Downwards %s 0", 1 - 2 * plane, direction == 0 ? ">" : "<");
}

std::string Date(double unixSeconds) {
    const std::time_t t = static_cast<std::time_t>(unixSeconds);
    char text[32];
    std::strftime(text, sizeof(text), "%Y-%m-%d %H:%M", std::gmtime(&t));
    return text;
}

// The first quartile, the median and the third quartile (linear interpolation), NaN without values
std::array<double, 3> Quartiles(std::vector<double> values) {
    std::array<double, 3> q = {NAN, NAN, NAN};
    if (values.empty()) return q;
    std::sort(values.begin(), values.end());
    const std::array<double, 3> p = {0.25, 0.5, 0.75};
    for (size_t k = 0; k < p.size(); k++) {
        const double x = p[k] * (values.size() - 1);
        const size_t i = static_cast<size_t>(x);
        const double next = i + 1 < values.size() ? values[i + 1] : values[i];
        q[k] = values[i] + (x - i) * (next - values[i]);
    }
    return q;
}

// The width (q3 - q1) / q2 of quartiles
double Width(const std::array<double, 3>& q) { return q[1] != 0 ? (q[2] - q[0]) / q[1] : NAN; }

// A histogram of RDataFrame kept after the data frame (no directory)
template <class T>
std::unique_ptr<T> Detach(const T& h, const std::string& name) {
    auto copy = std::unique_ptr<T>(static_cast<T*>(h.Clone(name.c_str())));
    copy->SetDirectory(nullptr);
    return copy;
}

// The alphas of a direction in a run
struct Direction {
    long long counts = 0;
    double rate = 0, error = 0;  // per hour
    std::unique_ptr<TH1D> energy, length, angle, time;
    std::unique_ptr<TH2D> origin;
};

// A run and plane (a dataset)
struct Sample {
    int run = 0, plane = 0;
    std::string name, label;
    std::string tag, type;
    size_t files = 0;
    double start = 0, end = 0, seconds = 0;
    long long events = 0, alphas = 0;
    bool balance = true;  // the X/Y energy balance cut (the column in the dataset)
    std::array<double, 3> energy{}, length{};  // quartiles of all the alphas
    // The quartiles of the energy in the bins in time with at least kMinBinAlphas alphas: the centre of the
    // bin, q1, q2, q3
    std::vector<std::array<double, 4>> energyTime;
    std::array<Direction, 2> directions;
    std::unique_ptr<TH2D> lengthEnergy;  // all the alphas
};

// The samples of the folder: Alphas<run>_Plane<plane> of Dataset_Alphas<run>_Plane<plane>.root, in order of
// run and plane
std::vector<std::pair<int, int>> FindSamples(const std::string& directory) {
    const std::regex pattern("Dataset_Alphas([0-9]+)_Plane([0-9]+)\\.root");
    std::vector<std::pair<int, int>> samples;
    TSystemDirectory folder("datasets", directory.c_str());
    std::unique_ptr<TList> files(folder.GetListOfFiles());
    if (!files) return samples;
    for (auto object : *files) {
        const std::string file = object->GetName();
        std::smatch match;
        if (!std::regex_match(file, match, pattern)) continue;
        samples.emplace_back(std::stoi(match[1]), std::stoi(match[2]));
    }
    std::sort(samples.begin(), samples.end());
    return samples;
}

std::string SampleName(int run, int plane) { return Form("Alphas%d_Plane%d", run, plane); }

Sample ReadSample(const std::string& directory, int number, int plane) {
    Sample sample;
    sample.run = number;
    sample.plane = plane;
    sample.name = SampleName(number, plane);
    TRestDataSet dataSet(directory + "/Dataset_" + sample.name + ".root");
    const auto& runs = dataSet.GetRuns();
    sample.files = runs.size();
    if (!runs.empty()) {
        sample.tag = runs[0].run->GetRunTag();
        sample.type = runs[0].run->GetRunType();
        sample.start = runs[0].run->GetStartTime();
        sample.end = runs[0].run->GetEndTime();
        for (const auto& r : runs) {
            sample.start = std::min(sample.start, r.run->GetStartTime());
            sample.end = std::max(sample.end, r.run->GetEndTime());
        }
    }
    sample.seconds = dataSet.GetTotalTime();
    const double hours = sample.seconds / 3600;
    // The bins in time: about kTimeBins in the run, at least an hour each
    const double binSeconds = std::max(3600., (sample.end - sample.start) / kTimeBins);
    const int timeBins = std::max(1, static_cast<int>(std::ceil((sample.end - sample.start) / binSeconds)));

    auto frame = dataSet.GetDataFrame();
    sample.balance = frame.HasColumn(kBalanceColumn);
    auto all = frame.Count();
    auto alphas = frame.Filter(Alphas(sample.balance))
                      .Define("time", "double(timeSeconds)")
                      .Define("energy", "double(tckLineAna_Energy)")
                      .Define("length", "double(tckLineAna_Length)")
                      .Define("angle", "double(tckLineAna_Angle)")
                      .Define("x", "double(tckLineAna_OriginX)")
                      .Define("y", "double(tckLineAna_OriginY)");
    auto nAlphas = alphas.Count();
    auto energies = alphas.Take<double>("energy");
    auto lengths = alphas.Take<double>("length");
    auto times = alphas.Take<double>("time");
    auto lengthEnergy = alphas.Histo2D({"lengthEnergy", "", kLengthBins, 0, kLengthMax, kEnergyBins, 0,
                                        kEnergyMax},
                                       "length", "energy");
    std::array<ROOT::RDF::RResultPtr<ULong64_t>, 2> counts;
    std::array<ROOT::RDF::RResultPtr<TH1D>, 2> energy, length, angle, time;
    std::array<ROOT::RDF::RResultPtr<TH2D>, 2> origin;
    for (size_t d = 0; d < kDirections.size(); d++) {
        auto selected = alphas.Filter(DirectionCut(d, plane));
        counts[d] = selected.Count();
        energy[d] = selected.Histo1D({"energy", "", kEnergyBins, 0, kEnergyMax}, "energy");
        length[d] = selected.Histo1D({"length", "", kLengthBins, 0, kLengthMax}, "length");
        angle[d] = selected.Histo1D({"angle", "", kAngleBins, 0, TMath::Pi()}, "angle");
        const double timeEnd = sample.start + timeBins * binSeconds;
        time[d] = selected.Histo1D({"time", "", timeBins, sample.start, timeEnd}, "time");
        origin[d] = selected.Histo2D(
            {"origin", "", kHitmapBins, -kHalfSize, kHalfSize, kHitmapBins, -kHalfSize, kHalfSize}, "x", "y");
    }
    sample.events = static_cast<long long>(*all);
    sample.alphas = static_cast<long long>(*nAlphas);
    sample.energy = Quartiles(*energies);
    sample.length = Quartiles(*lengths);
    // The quartiles of the energy in each bin in time with at least kMinBinAlphas alphas
    std::vector<std::vector<double>> binEnergies(timeBins);
    for (size_t j = 0; j < times->size(); j++) {
        const int b = static_cast<int>(((*times)[j] - sample.start) / binSeconds);
        if (b >= 0 && b < timeBins) binEnergies[b].push_back((*energies)[j]);
    }
    for (int b = 0; b < timeBins; b++) {
        if (static_cast<int>(binEnergies[b].size()) < kMinBinAlphas) continue;
        const auto q = Quartiles(binEnergies[b]);
        const double centre = std::min(sample.start + (b + 0.5) * binSeconds, sample.end);
        sample.energyTime.push_back({centre, q[0], q[1], q[2]});
    }
    sample.lengthEnergy = Detach(*lengthEnergy, sample.name + "_lengthEnergy");
    for (size_t d = 0; d < kDirections.size(); d++) {
        auto& direction = sample.directions[d];
        const std::string tag = sample.name + "_" + kDirectionNames[d];
        direction.counts = static_cast<long long>(*counts[d]);
        if (hours > 0) {
            direction.rate = direction.counts / hours;
            direction.error = std::sqrt(static_cast<double>(direction.counts)) / hours;
        }
        direction.energy = Detach(*energy[d], tag + "_energy");
        direction.length = Detach(*length[d], tag + "_length");
        direction.angle = Detach(*angle[d], tag + "_angle");
        direction.time = Detach(*time[d], tag + "_time");
        direction.origin = Detach(*origin[d], tag + "_origin");
    }
    return sample;
}

// A cell of the table: the counts and the rate per hour with its statistical error
std::string Cell(const Direction& d) { return Form("%lld  %.3g +- %.2g", d.counts, d.rate, d.error); }

// A cell of the table: the median and the width (q3 - q1) / q2 in %
std::string MedianCell(const std::array<double, 3>& q, const char* format) {
    const std::string median = Form(format, q[1]);  // apart: Form reuses its buffer
    return median + Form(" (%.0f %%)", 100 * Width(q));
}

// The title of the current pad (a frame drawn with "axis" has none), kept in keep
void PadTitle(const std::string& text, std::vector<std::unique_ptr<TObject>>& keep) {
    auto title = std::make_unique<TLatex>(0.5, 0.95, text.c_str());
    title->SetNDC();
    title->SetTextAlign(22);
    title->SetTextSize(0.06);
    title->Draw();
    keep.push_back(std::move(title));
}

// The fiducial square on the current pad, kept in keep
void DrawSquare(std::vector<std::unique_ptr<TObject>>& keep) {
    auto square = std::make_unique<TBox>(-kFiducialHalfSide, -kFiducialHalfSide, kFiducialHalfSide,
                                         kFiducialHalfSide);
    square->SetFillStyle(0);
    square->SetLineColor(kBlack);
    square->SetLineStyle(2);
    square->SetLineWidth(2);
    square->Draw();
    keep.push_back(std::move(square));
}

// A histogram of the run page: drawn with its axis titles and colour
void DrawHistogram(TH1& h, const char* xTitle, const char* yTitle, int color, const char* option) {
    h.SetLineColor(color);
    h.SetLineWidth(2);
    h.GetXaxis()->SetTitle(xTitle);
    h.GetYaxis()->SetTitle(yTitle);
    h.Draw(option);
}

// The frame of a plot against the samples (a bin per sample labelled with it), drawn on the current pad
std::unique_ptr<TH1D> SampleFrame(const std::string& name, const std::string& title,
                                  const std::vector<Sample>& samples, double minimum, double maximum) {
    auto frame = std::make_unique<TH1D>(name.c_str(), title.c_str(), static_cast<int>(samples.size()), 0.5,
                                        samples.size() + 0.5);
    frame->SetDirectory(nullptr);
    for (size_t i = 0; i < samples.size(); i++) {
        frame->GetXaxis()->SetBinLabel(i + 1, samples[i].label.c_str());
    }
    if (samples.size() > kMaxLegend) frame->GetXaxis()->LabelsOption("v");
    frame->GetXaxis()->SetLabelSize(0.06);
    frame->GetYaxis()->SetLabelSize(0.06);
    frame->GetYaxis()->SetTitleSize(0.06);
    frame->GetYaxis()->SetTitleOffset(0.6);
    frame->SetMinimum(minimum);
    frame->SetMaximum(maximum > minimum ? maximum : minimum + 1);
    frame->Draw("axis");
    return frame;
}

// The medians of the samples with bars from the first to the third quartile
std::unique_ptr<TGraphAsymmErrors> MedianGraph(const std::vector<Sample>& samples, bool energy,
                                               double& maximum) {
    auto graph = std::make_unique<TGraphAsymmErrors>();
    for (size_t i = 0; i < samples.size(); i++) {
        const auto& q = energy ? samples[i].energy : samples[i].length;
        if (std::isnan(q[1])) continue;
        const int n = graph->GetN();
        graph->SetPoint(n, i + 1, q[1]);
        graph->SetPointError(n, 0, 0, q[1] - q[0], q[2] - q[1]);
        maximum = std::max(maximum, q[2]);
    }
    graph->SetMarkerStyle(20);
    graph->SetMarkerColor(kBlack);
    graph->SetLineColor(kBlack);
    return graph;
}

}  // namespace

void AlphaSummary(const std::string& directory = ".", const std::string& sampleList = "",
                  const std::string& outputFileName = "AlphaSummary.pdf") {
    gStyle->SetOptStat(0);
    gStyle->SetPalette(kBird);
    auto found = FindSamples(directory);
    // Only the samples of the list (names separated by spaces), if any
    std::vector<std::string> selected;
    std::istringstream list(sampleList);
    for (std::string name; list >> name;) selected.push_back(name);
    if (!selected.empty()) {
        found.erase(std::remove_if(found.begin(), found.end(),
                                   [&selected](const std::pair<int, int>& s) {
                                       return std::find(selected.begin(), selected.end(),
                                                        SampleName(s.first, s.second)) == selected.end();
                                   }),
                    found.end());
    }
    if (found.empty()) {
        std::printf("No Dataset_Alphas<run>_Plane<plane>.root of the samples in %s\n", directory.c_str());
        return;
    }
    // The labels: the run, and its plane when there are several planes
    bool planes = false;
    for (const auto& s : found) planes = planes || s.second != found[0].second;
    std::vector<Sample> samples;
    for (const auto& s : found) {
        samples.push_back(ReadSample(directory, s.first, s.second));
        samples.back().label = planes ? Form("%d P%d", s.first, s.second) : std::to_string(s.first);
    }

    // Table
    std::printf("\nAlphas: origin in |x|, |y| < %.0f mm, energy > %.0f ADC, largest amplitude > %.0f\n"
                "ADC, |X/Y energy balance| < %g, strips with signal < %.0f (AlphaPlots.yaml); towards the\n"
                "readout: the origin farther from the readout than the end (e.g. from the cathode), towards\n"
                "the cathode the opposite. Rates per hour with their statistical error; median energy (ADC)\n"
                "and length (mm) of the alphas with their width (q3 - q1) / q2.\n\n",
                kFiducialHalfSide, kMinEnergy, kMinAmplitude, kMaxEnergyBalance, kMaxSignals);
    int tagWidth = 3;
    for (const auto& s : samples) tagWidth = std::max(tagWidth, static_cast<int>(s.tag.size()));
    const auto plotted = [](const Sample& s) { return s.seconds >= kMinHours * 3600 && s.alphas > 0; };
    std::printf("%5s %5s  %-*s %-6s %5s  %-16s %7s %9s %7s  %-24s %-24s %-16s %-12s %s\n", "Run", "Plane",
                tagWidth, "Tag", "Type", "Files", "Start (UTC)", "Hours", "Events", "Alphas",
                "Readout (N, rate/h)", "Cathode (N, rate/h)", "Energy", "Length", "Notes");
    for (const auto& s : samples) {
        std::string notes = s.balance ? "" : "without the balance cut (no column); ";
        if (!plotted(s)) notes += Form("not in the plots (< %g h or no alphas)", kMinHours);
        std::printf("%5d %5d  %-*s %-6s %5zu  %-16s %7.2f %9lld %7lld  %-24s %-24s %-16s %-12s %s\n", s.run,
                    s.plane, tagWidth, s.tag.c_str(), s.type.c_str(), s.files, Date(s.start).c_str(),
                    s.seconds / 3600, s.events, s.alphas, Cell(s.directions[0]).c_str(),
                    Cell(s.directions[1]).c_str(), MedianCell(s.energy, "%.4g").c_str(),
                    MedianCell(s.length, "%.1f").c_str(), notes.c_str());
    }
    // The plots: only the runs long enough, with alphas
    samples.erase(std::remove_if(samples.begin(), samples.end(),
                                 [&plotted](const Sample& s) { return !plotted(s); }),
                  samples.end());
    if (samples.empty()) {
        std::printf("\nNo run of at least %g h with alphas: no plots\n", kMinHours);
        return;
    }

    TCanvas canvas("canvas", "", 1600, 1000);
    const std::string pdf = outputFileName;
    canvas.Print((pdf + "[").c_str());
    std::vector<std::unique_ptr<TObject>> keep;

    // 1. The rate of each run, each direction, and the median energy and length of its alphas
    {
        canvas.Clear();
        canvas.Divide(1, 3);
        canvas.cd(1);
        gPad->SetGrid();
        std::array<std::unique_ptr<TGraphErrors>, 2> graphs;
        double maximum = 0;
        for (size_t d = 0; d < kDirections.size(); d++) {
            graphs[d] = std::make_unique<TGraphErrors>();
            for (size_t i = 0; i < samples.size(); i++) {
                const auto& direction = samples[i].directions[d];
                graphs[d]->SetPoint(i, i + 1 + (d == 0 ? -0.1 : 0.1), direction.rate);
                graphs[d]->SetPointError(i, 0, direction.error);
                maximum = std::max(maximum, direction.rate + direction.error);
            }
            graphs[d]->SetMarkerStyle(20 + d);
            graphs[d]->SetMarkerColor(d == 0 ? kBlue + 1 : kRed + 1);
            graphs[d]->SetLineColor(d == 0 ? kBlue + 1 : kRed + 1);
        }
        auto rateFrame = SampleFrame("rateFrame", ";;Alphas per hour", samples, 0, 1.2 * maximum);
        PadTitle("Rate of the alphas", keep);
        auto legend = std::make_unique<TLegend>(0.75, 0.75, 0.9, 0.9);
        for (size_t d = 0; d < kDirections.size(); d++) {
            graphs[d]->Draw("P");
            legend->AddEntry(graphs[d].get(), kDirections[d], "lp");
        }
        legend->Draw();
        keep.push_back(std::move(rateFrame));
        keep.push_back(std::move(legend));
        for (auto& g : graphs) keep.push_back(std::move(g));
        for (int k = 0; k < 2; k++) {
            canvas.cd(2 + k);
            gPad->SetGrid();
            double medianMaximum = 0;
            auto graph = MedianGraph(samples, k == 0, medianMaximum);
            auto frame = SampleFrame(k == 0 ? "energyFrame" : "lengthFrame",
                                     k == 0 ? ";;Energy (ADC)" : ";;Length (mm)", samples, 0,
                                     1.2 * medianMaximum);
            PadTitle(k == 0 ? "Median energy of the alphas (first to third quartile)"
                            : "Median length of the alphas (first to third quartile)",
                     keep);
            graph->Draw("P");
            keep.push_back(std::move(frame));
            keep.push_back(std::move(graph));
        }
        canvas.Print(pdf.c_str());
    }

    // 2. The energy spectra of each direction (rate per bin)
    {
        canvas.Clear();
        canvas.Divide(2, 1);
        for (size_t d = 0; d < kDirections.size(); d++) {
            canvas.cd(d + 1);
            gPad->SetLogy();
            auto legend = std::make_unique<TLegend>(0.65, 0.65, 0.88, 0.88);
            double maximum = 0;
            std::vector<std::unique_ptr<TH1D>> spectra;
            for (size_t i = 0; i < samples.size(); i++) {
                auto h = Detach(*samples[i].directions[d].energy, Form("spectrum%zu_%zu", d, i));
                if (samples[i].seconds > 0) h->Scale(3600 / samples[i].seconds);
                maximum = std::max(maximum, h->GetMaximum());
                spectra.push_back(std::move(h));
            }
            for (size_t i = 0; i < samples.size(); i++) {
                auto& h = *spectra[i];
                h.SetTitle(Form("%s;Energy (ADC);Alphas per hour per bin", kDirections[d]));
                h.SetMaximum(maximum > 0 ? 3 * maximum : 1);
                h.SetMinimum(maximum > 0 ? maximum * 1e-4 : 0.1);
                DrawHistogram(h, "Energy (ADC)", "Alphas per hour per bin", Color(i),
                              i == 0 ? "hist" : "hist same");
                legend->AddEntry(&h, Form("Run %s", samples[i].label.c_str()), "l");
            }
            if (samples.size() <= kMaxLegend) legend->Draw();
            keep.push_back(std::move(legend));
            for (auto& h : spectra) keep.push_back(std::move(h));
        }
        canvas.Print(pdf.c_str());
    }

    // 3. The rate against time of each direction
    {
        canvas.Clear();
        canvas.Divide(1, 2);
        double first = samples[0].start, last = samples[0].end;
        for (const auto& s : samples) {
            first = std::min(first, s.start);
            last = std::max(last, s.end);
        }
        for (size_t d = 0; d < kDirections.size(); d++) {
            canvas.cd(d + 1);
            gPad->SetGrid();
            gPad->SetRightMargin(0.1);  // the legend of the runs
            std::vector<std::unique_ptr<TGraphErrors>> graphs;
            double maximum = 0;
            for (size_t i = 0; i < samples.size(); i++) {
                const auto& h = *samples[i].directions[d].time;
                auto graph = std::make_unique<TGraphErrors>();
                const double hours = h.GetBinWidth(1) / 3600;
                for (int b = 1; b <= h.GetNbinsX(); b++) {
                    // Only the bins inside the run (the last one may end after it)
                    const double lo = h.GetBinLowEdge(b);
                    const double hi = std::min(lo + h.GetBinWidth(b), samples[i].end);
                    if (hi <= lo) continue;
                    const double binHours = std::min(hours, (hi - lo) / 3600);
                    const double content = h.GetBinContent(b);
                    const int n = graph->GetN();
                    graph->SetPoint(n, (lo + hi) / 2, content / binHours);
                    graph->SetPointError(n, (hi - lo) / 2, std::sqrt(content) / binHours);
                    maximum = std::max(maximum, (content + std::sqrt(content)) / binHours);
                }
                graph->SetMarkerStyle(20);
                graph->SetMarkerSize(0.6);
                graph->SetMarkerColor(Color(i));
                graph->SetLineColor(Color(i));
                graphs.push_back(std::move(graph));
            }
            const double margin = 0.02 * (last - first);
            const std::string frameTitle = std::string(kDirections[d]) + ";Date (UTC);Alphas per hour";
            auto frame = std::make_unique<TH1D>(Form("timeFrame%zu", d), frameTitle.c_str(), 100,
                                                first - margin, last + margin);
            frame->SetDirectory(nullptr);
            frame->GetXaxis()->SetTimeDisplay(1);
            frame->GetXaxis()->SetTimeFormat("%d/%m %H:%M%F1970-01-01 00:00:00");
            frame->GetXaxis()->SetTimeOffset(0, "gmt");
            frame->SetMinimum(0);
            frame->SetMaximum(maximum > 0 ? 1.2 * maximum : 1);
            frame->Draw("axis");
            PadTitle(kDirections[d], keep);
            auto legend = std::make_unique<TLegend>(0.91, 0.1, 0.99, 0.9);
            for (size_t i = 0; i < graphs.size(); i++) {
                graphs[i]->Draw("P");
                legend->AddEntry(graphs[i].get(), Form("Run %s", samples[i].label.c_str()), "lp");
            }
            if (samples.size() <= kMaxLegend) legend->Draw();
            keep.push_back(std::move(legend));
            keep.push_back(std::move(frame));
            for (auto& g : graphs) keep.push_back(std::move(g));
        }
        canvas.Print(pdf.c_str());
    }

    // 4. The median energy of the alphas against time
    {
        canvas.Clear();
        canvas.SetGrid();
        canvas.SetRightMargin(0.1);  // the legend of the runs
        double first = samples[0].start, last = samples[0].end, maximum = 0;
        std::vector<std::unique_ptr<TGraphAsymmErrors>> graphs;
        for (size_t i = 0; i < samples.size(); i++) {
            const auto& s = samples[i];
            first = std::min(first, s.start);
            last = std::max(last, s.end);
            auto graph = std::make_unique<TGraphAsymmErrors>();
            for (const auto& point : s.energyTime) {
                const int n = graph->GetN();
                graph->SetPoint(n, point[0], point[2]);
                graph->SetPointError(n, 0, 0, point[2] - point[1], point[3] - point[2]);
                maximum = std::max(maximum, point[3]);
            }
            graph->SetMarkerStyle(20);
            graph->SetMarkerSize(0.6);
            graph->SetMarkerColor(Color(i));
            graph->SetLineColor(Color(i));
            graphs.push_back(std::move(graph));
        }
        const double margin = 0.02 * (last - first);
        auto frame = std::make_unique<TH1D>("energyTimeFrame", ";Date (UTC);Energy (ADC)", 100,
                                            first - margin, last + margin);
        frame->SetDirectory(nullptr);
        frame->GetXaxis()->SetTimeDisplay(1);
        frame->GetXaxis()->SetTimeFormat("%d/%m %H:%M%F1970-01-01 00:00:00");
        frame->GetXaxis()->SetTimeOffset(0, "gmt");
        frame->SetMinimum(0);
        frame->SetMaximum(maximum > 0 ? 1.2 * maximum : 1);
        frame->Draw("axis");
        PadTitle(Form("Median energy of the alphas (first to third quartile, bins with >= %d alphas)",
                      kMinBinAlphas),
                 keep);
        auto legend = std::make_unique<TLegend>(0.91, 0.1, 0.99, 0.9);
        for (size_t i = 0; i < graphs.size(); i++) {
            if (graphs[i]->GetN() > 0) graphs[i]->Draw("P");
            legend->AddEntry(graphs[i].get(), Form("Run %s", samples[i].label.c_str()), "lp");
        }
        if (samples.size() <= kMaxLegend) legend->Draw();
        canvas.Print(pdf.c_str());
        keep.push_back(std::move(legend));
        keep.push_back(std::move(frame));
        for (auto& g : graphs) keep.push_back(std::move(g));
        canvas.SetGrid(0, 0);
    }

    // 5. A page per run
    for (size_t i = 0; i < samples.size(); i++) {
        auto& s = samples[i];
        canvas.Clear();
        auto title = std::make_unique<TLatex>(
            0.01, 0.975,
            Form("Run %d  plane %d  %s  %s  %zu files  %s  %.2f h  %lld events  %lld alphas%s", s.run,
                 s.plane, s.tag.c_str(), s.type.c_str(), s.files, Date(s.start).c_str(), s.seconds / 3600,
                 s.events, s.alphas, s.balance ? "" : "  (without the balance cut)"));
        title->SetNDC();
        title->SetTextSize(0.022);
        title->Draw();
        // The pad of the panels, deleted by the canvas when it is cleared (as those of Divide)
        auto* pad = new TPad(Form("pad%zu", i), "", 0, 0, 1, 0.95);
        pad->SetBit(kCanDelete);
        pad->Draw();
        pad->cd();
        pad->Divide(3, 2);
        for (size_t d = 0; d < kDirections.size(); d++) {
            auto& direction = s.directions[d];
            pad->cd(1 + d);
            gPad->SetLeftMargin(0.14);
            gPad->SetRightMargin(0.14);
            direction.origin->SetTitle(Form("Origin, %s: %lld alphas, %.3g +- %.2g per hour;X (mm);Y (mm)",
                                            kDirections[d], direction.counts, direction.rate,
                                            direction.error));
            direction.origin->Draw("colz");
            DrawSquare(keep);
        }
        pad->cd(3);
        gPad->SetLeftMargin(0.14);
        gPad->SetRightMargin(0.14);
        gPad->SetLogz();
        s.lengthEnergy->SetTitle("All the alphas;Length (mm);Energy (ADC)");
        s.lengthEnergy->Draw("colz");
        // Energy, length and angle of each direction
        const std::array<const char*, 3> xTitles = {"Energy (ADC)", "Length (mm)", "Angle (rad)"};
        for (size_t k = 0; k < xTitles.size(); k++) {
            pad->cd(4 + k);
            auto histogram = [k](Direction& direction) {
                if (k == 0) return direction.energy.get();
                return k == 1 ? direction.length.get() : direction.angle.get();
            };
            auto legend = std::make_unique<TLegend>(0.6, 0.75, 0.88, 0.88);
            double maximum = 0;
            for (auto& direction : s.directions) {
                maximum = std::max(maximum, histogram(direction)->GetMaximum());
            }
            for (size_t d = 0; d < kDirections.size(); d++) {
                TH1D* h = histogram(s.directions[d]);
                h->SetTitle("");
                h->SetMaximum(maximum > 0 ? 1.15 * maximum : 1);
                DrawHistogram(*h, xTitles[k], "Alphas", d == 0 ? kBlue + 1 : kRed + 1,
                              d == 0 ? "hist" : "hist same");
                legend->AddEntry(h, kDirections[d], "l");
            }
            legend->Draw();
            keep.push_back(std::move(legend));
        }
        canvas.cd();
        canvas.Print(pdf.c_str());
        keep.push_back(std::move(title));
    }
    canvas.Print((pdf + "]").c_str());
    std::printf("\n%s written\n", pdf.c_str());
}
