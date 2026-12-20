import SwiftUI

struct CompressionEditor: View {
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

    private var target: CompressionTarget? { state.options.compression.target }
    private var locked: Bool { state.options.compression.keepOriginalDimensions }
    private var previewKey: PreviewKey {
        PreviewKey(target: target, locked: locked, inputs: state.sources, retry: retry)
    }
    private var preview: Preview? { previewKey == completedKey ? result : nil }
    private var batch: Bool { state.sources.count > 1 }
    private var firstSize: Int64 { (try? SizeChange.total(Array(state.sources.prefix(1)))) ?? 0 }

    var body: some View {
        VStack(spacing: 9) {
            HStack {
                Text("Compress").font(.system(size: 20, design: .serif)).layoutPriority(1)
                Spacer()
                Text(state.sourceLabel).lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(muted).help(state.sourceLabel)
            }
            controls
            Toggle(isOn: $state.options.compression.keepOriginalDimensions) {
                Text("Keep original dimensions")
                    .font(.system(size: 13))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch).controlSize(.small).frame(height: 23)
            .help("Turn off to let Smart Compression resize the image if needed.")
            .accessibilityHint("Turn off to let Smart Compression reduce pixel dimensions.")
            status.frame(maxWidth: .infinity, minHeight: 64, maxHeight: 64)
                .background(Color(white: 0.10), in: RoundedRectangle(cornerRadius: 12))
            if state.comparing {
                Group {
                    if case .ready(let plan) = preview, let comparison = plan.comparison {
                        TargetComparison(comparison: comparison)
                    } else {
                        Color.clear
                    }
                }.frame(height: 145)
            }
            HStack {
                OutputPicker(state: state, actions: actions)
                Spacer(minLength: 8)
                if case .ready(let plan) = preview, plan.comparison != nil {
                    Button(state.comparing ? "Hide preview" : "Compare") {
                        state.comparing.toggle()
                        actions.resizePanel()
                    }.buttonStyle(.plain).foregroundStyle(accent).fixedSize()
                }
            }
            Text(footnote)
                .foregroundStyle(state.jobError == nil ? muted : accent)
                .font(.system(size: 12)).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                .help(footnote)
            Spacer(minLength: 0)
            HStack {
                Button("Back", action: actions.back).buttonStyle(ShelfButtonStyle())
                Button(action: activate) {
                    Text(buttonTitle).fontWeight(.semibold)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .foregroundStyle(.black).background(accent, in: RoundedRectangle(cornerRadius: 11))
                }
                .buttonStyle(.plain).keyboardShortcut(.defaultAction)
                .disabled(preview == nil).opacity(preview == nil ? 0.55 : 1)
            }.frame(height: 38)
        }
        .padding(.top, 9)
        .onChange(of: previewKey) { _, _ in state.jobError = nil }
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
                Text(state.options.compression.mode.rawValue).fontWeight(.medium)
            }
            .menuStyle(.borderlessButton).fixedSize()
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
                    .font(.system(size: 17, weight: .semibold)).monospacedDigit().frame(width: 46, alignment: .trailing)
            } else {
                TextField("Size", text: $state.options.compression.amount)
                    .multilineTextAlignment(.trailing).accessibilityLabel("Maximum file size")
                Picker("Unit", selection: $state.options.compression.unit) {
                    Text("KB").tag(TargetDraft.Unit.kb)
                    Text("MB").tag(TargetDraft.Unit.mb)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 98)
            }
        }.frame(height: 30)
    }

    @ViewBuilder private var status: some View {
        switch preview {
        case .ready(let plan) where !plan.entries.isEmpty:
            VStack(spacing: 6) {
                HStack(spacing: 7) {
                    Text(SizeChange.format(plan.sizes.input)).foregroundStyle(muted)
                    Image(systemName: "arrow.right").font(.caption).foregroundStyle(muted)
                    Text(SizeChange.format(plan.sizes.output)).fontWeight(.semibold)
                    Spacer(minLength: 3)
                    Text(plan.sizes.summary)
                        .foregroundStyle(accent)
                }
                .font(.system(size: 15)).lineLimit(1).minimumScaleFactor(0.8)
                HStack {
                    Text("JPEG quality  " + plan.qualityLabel)
                        .help("Encoder setting. Higher values generally preserve more detail.")
                    Spacer()
                    Text(dimensions(plan))
                }.font(.system(size: 12)).foregroundStyle(muted)
                    .lineLimit(1).minimumScaleFactor(0.85)
            }.monospacedDigit().padding(.horizontal, 13)
        case .ready:
            Text(batch ? "All selected files already fit." : "This file already fits. No copy needed.")
        case .blocked(let problem):
            let label = batch ? problem.name : (locked ? "Can’t fit at the original dimensions" : "That target is too small")
            VStack(spacing: 4) {
                Text(label).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Text(problem.minimum >= problem.original ? "None of the tested JPEGs were smaller."
                     : "Smallest tested JPEG: " + SizeChange.format(problem.minimum))
                    .foregroundStyle(muted)
            }.padding(.horizontal, 12)
        case .failed(let reason):
            Text(reason).padding(.horizontal, 12).lineLimit(3).help(reason)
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

    private var footnote: String {
        if let error = state.jobError { return error }
        if case .blocked(let problem) = preview {
            if locked { return "Allow resizing to try the same target." }
            if batch { return "Adjust the target or change the selection." }
            if problem.minimum >= problem.original {
                return "Keep the original to avoid a larger file."
            }
            return state.options.compression.mode == .size ? "Try a higher file size limit."
                : "Try a smaller reduction."
        }
        if batch { return "Target applies to each file. Transparency becomes white." }
        if case .ready(let plan) = preview, let first = plan.entries.first, first.quality < 50 {
            return "Fine detail may soften. Transparent areas turn white."
        }
        return "JPEG uses white for transparent areas."
    }

    private var buttonTitle: String {
        switch preview {
        case .ready(let plan):
            if plan.entries.isEmpty { return "Keep original" }
            return plan.entries.count == 1 ? "Save JPEG" : "Save \(plan.entries.count) JPEGs"
        case .blocked(let problem):
            if locked { return "Use Smart Compression" }
            if batch { return "Review selection" }
            if case .byteLimit = target, problem.minimum < problem.original { return "Try minimum size" }
            if problem.achievableReduction > 0 { return "Try \(problem.achievableReduction)%" }
            return "Keep original"
        case .failed: return "Try again"
        case nil: return "Save JPEG"
        }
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
