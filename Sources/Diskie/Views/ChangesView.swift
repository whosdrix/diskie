import SwiftUI
import Charts

/// Compares this scan with an earlier scan of the same disk or folder.
struct ChangesView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var session: ScanSession
    @State private var baselineDate: Date?
    @State private var leafOnly = true

    var body: some View {
        let history = model.history
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageHeader(title: "What changed",
                           subtitle: "Diskie keeps a small summary of every scan, so you can see which folders grew since last time.")
                if history.count < 2 {
                    Panel {
                        VStack(alignment: .leading, spacing: 6) {
                            Image(systemName: "clock").font(.system(size: 22, weight: .light)).foregroundStyle(Theme.textDim)
                                .padding(.bottom, 6)
                            Text("This is the first scan of \(session.target.title).").font(.system(size: 14, weight: .semibold))
                            Text("Scan it again in a few days and this page will show what grew, what shrank, and what's new.")
                                .font(.system(size: 12.5)).foregroundStyle(Theme.textDim)
                        }
                        .padding(20)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    trend(history)
                    comparison(history)
                }
            }
            .padding(.horizontal, 32).padding(.top, 28).padding(.bottom, 32)
            .frame(maxWidth: 900, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.canvas)
    }

    private func trend(_ history: [ScanSnapshot]) -> some View {
        let points = history.sorted { $0.date < $1.date }
        let values = points.map { Double($0.total) / 1e9 }
        let lo = values.min() ?? 0, hi = values.max() ?? 1
        let pad = max((hi - lo) * 0.35, hi * 0.002, 0.001)
        return Panel {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Size over time").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.textDim)
                    Spacer()
                    Text("\(points.count) scans").font(.figure(11, .regular)).foregroundStyle(Theme.textDim)
                }
                Chart(points) { s in
                    AreaMark(x: .value("Scan", s.date), yStart: .value("Base", lo - pad), yEnd: .value("Size", Double(s.total) / 1e9))
                        .foregroundStyle(LinearGradient(colors: [Theme.accent.opacity(0.22), Theme.accent.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("Scan", s.date), y: .value("Size", Double(s.total) / 1e9))
                        .foregroundStyle(Theme.accent)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    PointMark(x: .value("Scan", s.date), y: .value("Size", Double(s.total) / 1e9))
                        .foregroundStyle(Theme.accent)
                        .symbolSize(points.count > 12 ? 14 : 34)
                }
                .chartYScale(domain: (lo - pad)...(hi + pad))
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { v in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(Theme.line)
                        AxisValueLabel {
                            if let d = v.as(Double.self) { Text("\(d, format: .number.precision(.fractionLength(0...2))) GB").font(.figure(10, .regular)) }
                        }
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 5)) { _ in
                        AxisValueLabel().font(.figure(10, .regular))
                    }
                }
                .frame(height: 150)
            }
            .padding(16)
        }
    }

    @ViewBuilder
    private func comparison(_ history: [ScanSnapshot]) -> some View {
        let latest = history[0]
        let older = Array(history.dropFirst())
        let base = older.first { $0.date == baselineDate } ?? older[0]
        let changes = HistoryStore.diff(old: base, new: latest, leafOnly: leafOnly)
        let net = latest.total - base.total

        HStack(alignment: .lastTextBaseline, spacing: 16) {
            VStack(alignment: .leading, spacing: 0) {
                Text(Fmt.signedSize(net))
                    .font(.figure(30, .bold))
                    .foregroundStyle(net > 0 ? Theme.danger : Theme.good)
                Text("since \(Fmt.relative(base.date))").font(.system(size: 12)).foregroundStyle(Theme.textDim)
            }
            .accessibilityElement(children: .combine)
            Spacer()
            Toggle("Most specific folders only", isOn: $leafOnly)
            Picker("Compare with", selection: Binding(get: { base.date }, set: { baselineDate = $0 })) {
                ForEach(older) { s in Text("\(Fmt.date(s.date)) (\(Fmt.relative(s.date)))").tag(s.date) }
            }
            .frame(maxWidth: 300)
        }
        .font(.system(size: 13))
        .padding(.top, 4)

        if changes.isEmpty {
            Text("No folder changed by more than 1 MB.").font(.system(size: 13)).foregroundStyle(Theme.textDim)
        } else {
            let maxDelta = Double(changes.map { abs($0.delta) }.max() ?? 1)
            Panel {
                ForEach(Array(changes.enumerated()), id: \.element.id) { i, c in
                    if i > 0 { Hairline().padding(.leading, 14) }
                    let tone = c.delta > 0 ? Theme.danger : Theme.good
                    HStack(spacing: 10) {
                        Text(c.path).font(.system(size: 12.5)).lineLimit(1).truncationMode(.head)
                        if c.isNew { Tag(text: "New", color: Theme.warn) }
                        if c.isGone { Tag(text: "Gone", color: Theme.textDim) }
                        Spacer(minLength: 12)
                        GeometryReader { g in
                            RoundedRectangle(cornerRadius: 2, style: .continuous).fill(tone)
                                .frame(width: max(2, g.size.width * CGFloat(Double(abs(c.delta)) / maxDelta)))
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                        .frame(width: 130, height: 4)
                        .accessibilityHidden(true)
                        Text(Fmt.signedSize(c.delta))
                            .font(.figure(12.5))
                            .foregroundStyle(tone)
                            .frame(width: 92, alignment: .trailing)
                    }
                    .padding(.horizontal, 14).frame(height: 32)
                    .contentShape(Rectangle())
                    .help("Double-click to show in the map")
                    .onTapGesture(count: 2) {
                        let rootPath = session.root?.path ?? ""
                        let full = rootPath == "/" ? "/" + c.path : rootPath + "/" + c.path
                        if let n = session.root?.find(path: full) { model.showInMap(n) }
                    }
                }
            }
        }
    }
}
