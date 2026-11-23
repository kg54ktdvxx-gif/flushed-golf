// MARK: - BatchRunner.swift

// `--batch <dir>`: run the pipeline on every .mov/.mp4 directly inside a folder (not recursive),
// print one summary row per clip and write <dir>/summary.csv.

import Foundation

struct BatchRow {
    let name: String
    let frameRate: Double
    let shutter: String
    let windowsSource: String
    let addressTopRate: Double?
    let topImpactRate: Double?
    /// top→impact frames whose processed club kept its head (gate accepted).
    let topImpactHeadRate: Double?
    /// top→impact frames with a raw YOLO head observation (before the gate).
    let topImpactRawRate: Double?
    let impactFinishRate: Double?
    let totalRate: Double
    let topImpactGapMs: Double?
    let medianStreakPx: Double?
    let thermal: String
    let error: String?

    static func from(evaluation e: ClubTrackingEvaluation) -> BatchRow {
        BatchRow(
            name: e.clipName,
            frameRate: e.frameRate,
            shutter: e.shutterLabel,
            windowsSource: e.windows?.source.rawValue ?? "unphased",
            addressTopRate: e.stats(for: .addressToTop)?.rate,
            topImpactRate: e.stats(for: .topToImpact)?.rate,
            topImpactHeadRate: e.stats(for: .topToImpact)?.headRate,
            topImpactRawRate: e.stats(for: .topToImpact)?.rawRate,
            impactFinishRate: e.stats(for: .impactToFinish)?.rate,
            totalRate: e.totalStats.rate,
            topImpactGapMs: e.stats(for: .topToImpact)?.longestGapMs,
            medianStreakPx: e.streak.medianStreakPx,
            thermal: e.sidecar?.thermalStateAtStart ?? "n/a",
            error: nil
        )
    }

    static func failed(name: String, error: String) -> BatchRow {
        BatchRow(
            name: name, frameRate: 0, shutter: "n/a", windowsSource: "error",
            addressTopRate: nil, topImpactRate: nil, topImpactHeadRate: nil, topImpactRawRate: nil,
            impactFinishRate: nil, totalRate: 0,
            topImpactGapMs: nil, medianStreakPx: nil, thermal: "n/a", error: error
        )
    }
}

/// Video files directly inside `dir`, sorted by name.
func batchClipURLs(in dir: URL) throws -> [URL] {
    let contents = try FileManager.default.contentsOfDirectory(
        at: dir, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]
    )
    return contents
        .filter { ["mov", "mp4"].contains($0.pathExtension.lowercased()) }
        .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
        .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
}

// MARK: - Printing

private func pad(_ text: String, _ width: Int, left: Bool = false) -> String {
    let count = text.count
    if count >= width { return text }
    let padding = String(repeating: " ", count: width - count)
    return left ? text + padding : padding + text
}

private func pct(_ value: Double?) -> String {
    value.map { String(format: "%.1f%%", $0 * 100) } ?? "n/a"
}

private func num(_ value: Double?, _ format: String) -> String {
    value.map { String(format: format, $0) } ?? "n/a"
}

func printBatchTable(_ rows: [BatchRow]) {
    print("\n\u{2550}\u{2550}\u{2550} Batch Summary \u{2550}\u{2550}\u{2550}")
    let nameWidth = max(20, rows.map { $0.name.count }.max() ?? 0) + 2
    print(
        pad("Clip", nameWidth, left: true) + pad("fps", 5) + pad("Shutter", 14) + pad("top\u{2192}impact", 12)
            + pad("Head", 8) + pad("Raw", 8) + pad("Gap ms", 8) + pad("Streak px", 11) + pad("Thermal", 10) + pad("Windows", 14)
    )
    for row in rows {
        if let error = row.error {
            print(pad(row.name, nameWidth, left: true) + "ERROR: \(error)")
            continue
        }
        print(
            pad(row.name, nameWidth, left: true)
                + pad("\(Int(row.frameRate.rounded()))", 5)
                + pad(row.shutter, 14)
                + pad(pct(row.topImpactRate), 12)
                + pad(pct(row.topImpactHeadRate), 8)
                + pad(pct(row.topImpactRawRate), 8)
                + pad(num(row.topImpactGapMs, "%.0f"), 8)
                + pad(num(row.medianStreakPx, "%.1f"), 11)
                + pad(row.thermal, 10)
                + pad(row.windowsSource, 14)
        )
    }
}

// MARK: - CSV

private func csvField(_ text: String) -> String {
    if text.contains(",") || text.contains("\"") || text.contains("\n") {
        return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
    return text
}

private func csvNumber(_ value: Double?, _ format: String) -> String {
    value.map { String(format: format, $0) } ?? ""
}

func writeBatchCSV(_ rows: [BatchRow], to url: URL) throws {
    var lines = [
        "name,fps,shutter,top_impact_rate,top_impact_head_rate,top_impact_raw_rate,top_impact_longest_gap_ms,median_streak_px,thermal,address_top_rate,impact_finish_rate,total_rate,windows,error",
    ]
    for row in rows {
        lines.append([
            csvField(row.name),
            row.frameRate > 0 ? String(format: "%.3f", row.frameRate) : "",
            csvField(row.shutter),
            csvNumber(row.topImpactRate, "%.4f"),
            csvNumber(row.topImpactHeadRate, "%.4f"),
            csvNumber(row.topImpactRawRate, "%.4f"),
            csvNumber(row.topImpactGapMs, "%.1f"),
            csvNumber(row.medianStreakPx, "%.2f"),
            csvField(row.thermal),
            csvNumber(row.addressTopRate, "%.4f"),
            csvNumber(row.impactFinishRate, "%.4f"),
            row.error == nil ? String(format: "%.4f", row.totalRate) : "",
            csvField(row.windowsSource),
            csvField(row.error ?? ""),
        ].joined(separator: ","))
    }
    let text = lines.joined(separator: "\n") + "\n"
    try text.write(to: url, atomically: true, encoding: .utf8)
}
