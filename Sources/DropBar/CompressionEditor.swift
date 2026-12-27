import SwiftUI

struct CompressionEditor: View {
    let files: [ShelfItem]
    @ObservedObject var state: ShelfState
    let actions: ShelfActions

    private enum Preview {
        case ready(CompressionPlan)
        case blocked(CompressionPlan.Blocked)
        case failed(String)
    }

    @State private var result: Preview?
    @State private var completedKey: PreviewKey?
    @State private var retry = 0
    @State private var transparent = false

    private var target: CompressionTarget? { state.options.compression.target }
    private var locked: Bool { state.options.compression.keepOriginalDimensions }
    private var previewKey: PreviewKey {
        PreviewKey(target: target, locked: locked, inputs: state.sources, retry: retry)
    }
    private var preview: Preview? { previewKey == completedKey ? result : nil }
    private var batch: Bool { state.sources.count > 1 }
    private var firstSize: Int64 { (try? SizeChange.total(Array(state.sources.prefix(1)))) ?? 0 }

    var body: some View {
        VStack(spacing: 0) {
            SourceLine(files: files, label: state.sourceLabel) {
                if case .ready(let plan) = preview, plan.comparison != nil {
                    Button(state.comparing ? "Hide preview" : "Compare") {
                        state.comparing.toggle()
                        actions.resizePanel()
                    }
                    .buttonStyle(.plain).font(.system(size: 13)).foregroundStyle(accent).fixedSize()
                }
            }
            controls.padding(.horizontal, 4).padding(.top, 12)
            Toggle(isOn: $state.options.compression.keepOriginalDimensions) {
                Text("Keep original dimensions").font(.system(size: 13.5)).foregroundStyle(Color(white: 0.81))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch).controlSize(.small).tint(accent)
            .padding(.horizontal, 4).frame(height: 31).padding(.top, 11)
            .help("Turn off to let Smart Compression resize the image if needed.")
            .accessibilityHint("Turn off to let Smart Compression reduce pixel dimensions.")
            status.font(.system(size: 13)).frame(maxWidth: .infinity, minHeight: 40, maxHeight: 40, alignment: .leading)
                .padding(.horizontal, 4).padding(.top, 11)
            if state.comparing {
                Group {
                    if case .ready(let plan) = preview, let comparison = plan.comparison {
                        TargetComparison(comparison: comparison)
                    } else {
                        Color.clear
                    }
                }.frame(height: 145).padding(.top, 10)
            }
            SaveLine(state: state)
            ToolNote(text: note, isError: state.jobError != nil, height: state.noteHeight)
            Spacer(minLength: 0)
            ToolFooter(title: buttonTitle, enabled: preview != nil, replacing: saved, showsFolder: !saved.isEmpty,
                       state: state, actions: actions, start: activate)
        }
        .onAppear { transparent = state.sources.contains(where: ImageProcessor.hasTransparency) }
        .onChange(of: ToolNote.height(note), initial: true) { _, height in
            state.noteHeight = height
            actions.resizePanel()
        }
        .onChange(of: previewKey) { _, _ in state.jobError = nil }
        .onChange(of: state.options.replacing) { _, _ in state.jobError = nil }
        .task(id: previewKey) { [key = previewKey] in
            guard !Task.isCancelled, key == previewKey else { return }
            completedKey = nil
            result = nil
            guard let target = key.target else { closePreview(); return }
            do {
                try await Task.sleep(for: .milliseconds(180))
                let plan = try await SizeEstimator.shared.plan(target, inputs: key.inputs,
                                                               keepOriginalDimensions: key.locked)
                guard !Task.isCancelled, key == previewKey else { return }
                if plan.comparison == nil { closePreview() }
                result = .ready(plan)
            } catch let error as CompressionPlan.Blocked {
                guard !Task.isCancelled, key == previewKey else { return }
                closePreview()
                result = .blocked(error)
            } catch {
                guard !Task.isCancelled, key == previewKey else { return }
                closePreview()
                result = .failed(error.localizedDescription)
            }
            completedKey = key
        }
    }

    private struct PreviewKey: Equatable {
        let target: CompressionTarget?
        let locked: Bool
        let inputs: [URL]
        let retry: Int
    }

    private var controls: some View {
        HStack(spacing: 12) {
            Menu {
                Button("Reduce by") { state.options.compression.showPercentage(original: firstSize) }
                Button("File size limit") {
                    if state.options.compression.amount.isEmpty {
                        let limit = target?.limit(for: firstSize) ?? 0
                        state.options.compression.setLimit(limit > 0 ? limit : 100_000)
                    } else { state.options.compression.mode = .size }
                }
            } label: {
                Text(state.options.compression.mode.rawValue)
            }
            .menuStyle(.borderlessButton).fixedSize().padding(.leading, -3)
            .accessibilityLabel("Compression target")
            if state.options.compression.mode == .percentage {
                Slider(value: Binding(
                    get: { Double(state.options.compression.percent) },
                    set: { state.options.compression.setPercent(Int($0.rounded())) }
                ), in: 1...99, step: 1)
                .accessibilityLabel("Reduce file size by")
                .accessibilityValue("\(state.options.compression.percent) percent")
                .tint(accent)
                Text("\(state.options.compression.percent)%")
                    .font(.system(size: 14.5, weight: .semibold)).monospacedDigit().frame(width: 40, alignment: .trailing)
            } else {
                TextField("Size", text: $state.options.compression.amount).textFieldStyle(.plain)
                    .multilineTextAlignment(.trailing).monospacedDigit().accessibilityLabel("Maximum file size")
                    .padding(.horizontal, 10).frame(height: 31)
                    .background(Color(white: 0.12), in: RoundedRectangle(cornerRadius: 9))
                Segments(label: "Unit", selection: $state.options.compression.unit,
                         options: [("KB", .kb), ("MB", .mb)], padding: 11)
            }
        }
        .font(.system(size: 13.5)).frame(height: 30)
    }

    @ViewBuilder private var status: some View {
        switch preview {
        case .ready(let plan) where !plan.entries.isEmpty:
            VStack(spacing: 4) {
                HStack(spacing: 7) {
                    Text(SizeChange.format(plan.sizes.input)).foregroundStyle(muted)
                    Image(systemName: "arrow.right").font(.system(size: 10)).foregroundStyle(muted)
                    Text(SizeChange.format(plan.sizes.output)).fontWeight(.semibold)
                    Spacer(minLength: 3)
                    Text(plan.sizes.difference).foregroundStyle(accent)
                }
                .font(.system(size: 14.5))
                HStack {
                    Text("JPEG quality " + plan.qualityLabel)
                        .help("Encoder setting. Higher values generally preserve more detail.")
                    Spacer()
                    Text(dimensions(plan))
                }.font(.system(size: 12)).foregroundStyle(muted)
            }.lineLimit(1).minimumScaleFactor(0.85).monospacedDigit()
        case .ready:
            Text(batch ? "All selected files already fit." : "This file already fits. Nothing to save.")
        case .blocked(let problem):
            let label = batch ? problem.name : (locked ? "Can’t fit at the original dimensions" : "That target is too small")
            VStack(alignment: .leading, spacing: 4) {
                Text(label).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Text(problem.minimum >= problem.original ? "None of the tested JPEGs were smaller."
                     : "Smallest tested JPEG: " + SizeChange.format(problem.minimum))
                    .foregroundStyle(muted)
            }
        case .failed(let reason):
            Text(reason).foregroundStyle(accent).lineLimit(2).help(reason)
        case nil:
            if target == nil { Text("Enter a size greater than zero in KB or MB.") }
            else { HStack { ProgressView().controlSize(.small); Text("Finding the best fit…") } }
        }
    }

    private func dimensions(_ plan: CompressionPlan) -> String {
        if !batch, let file = plan.entries.first {
            let output = "\(file.width) × \(file.height) px"
            return file.resized ? "\(file.originalWidth) × \(file.originalHeight) → " + output : output
        }
        let resized = plan.entries.filter(\.resized).count
        let summary = "\(resized) resized"
        return plan.skipped > 0 ? summary + " · \(plan.skipped) already fit" : summary
    }

    private var note: String? {
        if let error = state.jobError { return error }
        switch preview {
        case .blocked where batch && !locked: return "Adjust the target or change the selection."
        case .ready(let plan) where !plan.entries.isEmpty:
            let soft = plan.entries.contains { $0.quality < 50 } ? "Fine detail may soften." : nil
            let parts = [soft, ContextTool.compress.warning(state.options, transparent: transparent)].compactMap { $0 }
            return parts.isEmpty ? nil : parts.joined(separator: " ")
        default: return nil
        }
    }

    /// The files this would write or replace. Empty when there is nothing to save.
    private var saved: [URL] {
        switch preview {
        case .ready(let plan): plan.entries.map(\.url)
        case .blocked, .failed: []
        case nil: state.sources
        }
    }

    private var buttonTitle: String {
        switch preview {
        case .ready(let plan):
            if plan.entries.isEmpty { return "Keep original" }
            if state.jobError != nil { return "Try again" }
            return saveTitle(plan.entries.count)
        case .blocked(let problem):
            if locked { return "Use Smart Compression" }
            if batch { return "Review selection" }
            if case .byteLimit = target, problem.minimum < problem.original { return "Try minimum size" }
            if problem.achievableReduction > 0 { return "Try \(problem.achievableReduction)%" }
            return "Keep original"
        case .failed: return "Try again"
        case nil: return saveTitle(state.sources.count)
        }
    }

    private func saveTitle(_ count: Int) -> String {
        ContextTool.compress.actionTitle(state.options, count: count, copies: state.copies)
    }

    private func activate() {
        switch preview {
        case .ready(let plan):
            if plan.entries.isEmpty { actions.back() } else { actions.saveJPEG(plan) }
        case .blocked(let problem):
            if locked {
                state.options.compression.keepOriginalDimensions = false
            } else if batch {
                actions.back()
            } else if case .byteLimit = target, problem.minimum < problem.original {
                state.options.compression.setLimit(problem.minimum)
            } else if case .reduction = target, problem.achievableReduction > 0 {
                state.options.compression.setPercent(problem.achievableReduction)
            } else {
                actions.back()
            }
        case .failed: retry += 1
        case nil: break
        }
    }

    private func closePreview() {
        if state.comparing {
            state.comparing = false
            actions.resizePanel()
        }
    }
}
