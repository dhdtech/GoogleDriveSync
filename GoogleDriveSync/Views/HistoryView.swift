import AppKit
import SwiftUI

struct HistoryView: View {
    @EnvironmentObject var syncManager: SyncManager
    @State private var selectedRunID: UUID?
    @State private var details: [SyncFileEvent] = []
    @State private var filter: HistoryFilter = .all
    @State private var limit = 200

    private var selectedRun: SyncRunSummary? {
        syncManager.recentRuns.first { $0.id == selectedRunID }
    }

    var body: some View {
        HSplitView {
            VStack(alignment: .leading, spacing: 0) {
                Picker("Filter", selection: $filter) {
                    Text("All").tag(HistoryFilter.all)
                    Text("Failed").tag(HistoryFilter.failed)
                    Text("Changes").tag(HistoryFilter.changes)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)

                List(syncManager.recentRuns, selection: $selectedRunID) { run in
                    HistoryRow(run: run)
                        .tag(run.id)
                }
                .listStyle(.inset)
                .frame(maxHeight: .infinity)
            }
            .frame(minWidth: 240, idealWidth: 280, maxWidth: 340, maxHeight: .infinity, alignment: .top)

            Group {
                if let run = selectedRun {
                    detail(for: run)
                } else {
                    ContentUnavailableView(
                        "Select a Run",
                        systemImage: "clock.arrow.circlepath",
                        description: Text("Sync results and file-level errors appear here.")
                    )
                }
            }
            .frame(minWidth: 360)
        }
        .task { await syncManager.loadHistory(limit: limit) }
        .onAppear {
            Task { await syncManager.loadHistory(limit: limit) }
        }
        .onChange(of: filter) { _, newValue in
            Task { await syncManager.setHistoryFilter(newValue, limit: limit) }
        }
        .onChange(of: selectedRunID) { _, _ in
            Task {
                guard let id = selectedRunID else {
                    details = []
                    return
                }
                details = await syncManager.historyDetails(for: id)
            }
        }
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button("Check All") {
                    Task { await syncManager.checkAll() }
                }
                .disabled(syncManager.isSyncing)

                Button("Sync All") {
                    Task { await syncManager.syncAll() }
                }
                .disabled(syncManager.isSyncing)

                Button("Load More") {
                    limit += 200
                    Task { await syncManager.loadHistory(limit: limit) }
                }
                .disabled(syncManager.recentRuns.count < limit)

                Spacer()
            }
            .padding(8)
        }
    }

    private func detail(for run: SyncRunSummary) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(run.folderName)
                        .font(.headline)
                    Text("\(run.trigger.rawValue.capitalized) · attempt \(run.attempt) · \(durationText(for: run))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(run.outcome.rawValue)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(run.outcome == .failed ? .red : .secondary)
            }

            if let error = run.errorSummary {
                Text(error)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.08))
                    .cornerRadius(6)
            }

            HStack(spacing: 12) {
                Label("\(run.filesTransferred) files", systemImage: "doc")
                Label(ByteCountFormatter.string(fromByteCount: run.bytesTransferred, countStyle: .file), systemImage: "arrow.up.arrow.down")
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            if details.isEmpty {
                Text("No file-level events recorded for this run.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                if run.trigger == .check {
                    let uploads = details.filter { $0.action == .pendingUpload }
                    let deletes = details.filter { $0.action == .pendingDelete }
                    let bytes = uploads.compactMap(\.size).reduce(0, +)
                    Text("\(uploads.count) to upload, \(deletes.count) to delete, \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Table(details) {
                    TableColumn("File", value: \.path)
                    TableColumn("Action") { event in
                        Text(event.action.rawValue)
                    }
                    TableColumn("Size") { event in
                        Text(event.size.map {
                            ByteCountFormatter.string(fromByteCount: $0, countStyle: .file)
                        } ?? "")
                    }
                    TableColumn("Reason") { event in
                        Text(event.message ?? "")
                            .textSelection(.enabled)
                    }
                }
            }

            HStack {
                if run.trigger == .check {
                    Button("Apply Now") {
                        guard let folder = syncManager.folders.first(where: { $0.id == run.folderID }) else { return }
                        Task { await syncManager.syncFolder(folder) }
                    }
                    .disabled(syncManager.isSyncing)
                }

                if run.trigger != .check {
                    Button("Retry") {
                        guard let folder = syncManager.folders.first(where: { $0.id == run.folderID }) else { return }
                        Task { await syncManager.syncFolder(folder) }
                    }
                    .disabled(syncManager.isSyncing)
                }

                Button("Copy Error") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(copyText(for: run), forType: .string)
                }
                .disabled(run.errorSummary == nil && details.allSatisfy { $0.message == nil })

                if let url = syncManager.historyLogURL(for: run.id) {
                    Button("Open Log") {
                        NSWorkspace.shared.open(url)
                    }
                }

                Button("Reveal Logs Folder") {
                    NSWorkspace.shared.open(syncManager.logsRootURL)
                }

                Spacer()
            }
            .controlSize(.small)
        }
        .padding()
    }

    private func durationText(for run: SyncRunSummary) -> String {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.hour, .minute, .second]
        formatter.unitsStyle = .abbreviated
        let seconds = max(0, run.finishedAt.timeIntervalSince(run.startedAt))
        return formatter.string(from: seconds) ?? ""
    }

    private func copyText(for run: SyncRunSummary) -> String {
        var lines: [String] = []
        if let error = run.errorSummary {
            lines.append(error)
        }
        for event in details where event.message != nil {
            lines.append("\(event.path): \(event.message ?? "")")
        }
        return lines.joined(separator: "\n")
    }
}

private struct HistoryRow: View {
    let run: SyncRunSummary

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .foregroundStyle(color)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 2) {
                Text(run.folderName)
                    .font(.callout)
                    .lineLimit(1)
                Text("\(run.startedAt.formatted(date: .omitted, time: .shortened)) · \(run.trigger.rawValue)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if run.hasDetails {
                Text("\(run.filesTransferred)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    private var icon: String {
        switch run.outcome {
        case .success: return "checkmark.circle.fill"
        case .failed: return "xmark.circle.fill"
        case .cancelled: return "minus.circle"
        case .checkComplete: return "magnifyingglass.circle"
        }
    }

    private var color: Color {
        switch run.outcome {
        case .success: return .green
        case .failed: return .red
        case .cancelled: return .secondary
        case .checkComplete: return .blue
        }
    }
}
