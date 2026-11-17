import SwiftUI

/// 模型管理: download and delete only. Rows show size and state.
struct ModelManagerView: View {
    var onClose: () -> Void = {}
    @State private var manager = ModelManager.shared
    @Bindable private var settings = SettingsStore.shared
    @State private var confirmDelete: ModelSpec?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("模型").font(AFont.serif(22))
                Spacer()
                Button("完成", action: onClose).buttonStyle(.plain)
                    .font(AFont.mono(10)).tracking(2).foregroundStyle(Palette.grey)
            }
            .padding(.top, 24).padding(.bottom, 6)
            Text("模型存在這台裝置上,不會上傳。下載後離線可用。")
                .font(AFont.sans(11, .light)).foregroundStyle(Palette.grey).padding(.bottom, 4)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    section("語音辨識", ModelCatalog.all.filter { $0.role == .asr })
                    section("潤飾", ModelCatalog.visibleLLMs)
                    section("說話人分離", ModelCatalog.all.filter { $0.role == .diarization })
                }
                .padding(.bottom, 24)
            }
        }
        .padding(.horizontal, 22)
        .background(Palette.paper.ignoresSafeArea())
        .preferredColorScheme(.light)
        .onAppear { manager.refresh() }
        .confirmationDialog("刪除這個模型?", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }),
                            titleVisibility: .visible) {
            Button("刪除", role: .destructive) { if let s = confirmDelete { manager.delete(s) }; confirmDelete = nil }
            Button("取消", role: .cancel) { confirmDelete = nil }
        }
    }

    private func section(_ title: String, _ specs: [ModelSpec]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            MonoCaption(text: title, tracking: 3.2).padding(.top, 22).padding(.bottom, 9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .bottom) { InkRule() }
            ForEach(specs) { spec in row(spec) }
        }
    }

    private func row(_ spec: ModelSpec) -> some View {
        let st = manager.status(of: spec)
        let selected = spec.role == .llm
            ? settings.llmModelID == spec.id
            : spec.role == .asr && ASRModelKind.forSpec(spec) == ASRModelKind.current
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(spec.title).font(AFont.sans(13.5, .medium)).foregroundStyle(Palette.ink)
                        if selected { Text("使用中").font(AFont.mono(8, .bold)).tracking(1.5).foregroundStyle(Palette.ink)
                            .padding(.horizontal, 4).padding(.vertical, 1).overlay(Rectangle().stroke(Palette.ink, lineWidth: 1)) }
                    }
                    Text(spec.summary).font(AFont.sans(10.5, .light)).foregroundStyle(Palette.grey)
                }
                Spacer(minLength: 8)
                action(spec, st, selected)
            }
            if case .downloading(let p) = st {
                ProgressBar(value: p)
                MonoCaption(text: "\(Int(p * 100))%  ·  \(sizeText(spec.bytes))", tracking: 1.5)
            } else if case .verifying = st {
                MonoCaption(text: "檢查檔案中…", tracking: 1.5)
            } else if case .failed(let msg) = st {
                Text(msg).font(AFont.sans(10.5)).foregroundStyle(Palette.ink)
            }
        }
        .padding(.vertical, 14)
        .overlay(alignment: .bottom) { InkRule(color: Palette.ghost) }
    }

    @ViewBuilder
    private func action(_ spec: ModelSpec, _ st: ModelStatus, _ selected: Bool) -> some View {
        switch st {
        case .ready:
            HStack(spacing: 14) {
                if spec.role == .llm && !selected {
                    link("使用") { settings.llmModelID = spec.id }
                }
                if spec.role == .asr, let kind = ASRModelKind.forSpec(spec), kind != ASRModelKind.current {
                    link("使用") { ASRModelKind.current = kind; manager.refresh() }
                }
                link("刪除") { confirmDelete = spec }
            }
        case .downloading:
            link("取消") { manager.cancel(spec) }
        case .verifying:
            EmptyView()
        case .notDownloaded, .failed:
            link(st == .notDownloaded ? "下載" : "重試", strong: true) { manager.download(spec) }
        }
    }

    private func link(_ title: String, strong: Bool = false, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Text(title).font(AFont.mono(10.5, strong ? .bold : .regular)).tracking(1.5)
                .foregroundStyle(strong ? Palette.ink : Palette.grey)
                .padding(.vertical, 4).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func sizeText(_ bytes: Int64) -> String {
        bytes >= 1_000_000_000 ? String(format: "%.1f GB", Double(bytes) / 1e9) : String(format: "%d MB", Int(bytes / 1_000_000))
    }
}

struct ProgressBar: View {
    var value: Double
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Rectangle().fill(Palette.ghost)
                Rectangle().fill(Palette.ink).frame(width: geo.size.width * CGFloat(max(0, min(1, value))))
            }
        }
        .frame(height: 3)
    }
}
