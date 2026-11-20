import SwiftUI

/// 會議模式: long recording, live transcript segments, then 概要 / 決議 / 待辦, with export.
struct MeetingView: View {
    @State private var model = MeetingController()
    @State private var tab = 0
    @Bindable private var settings = SettingsStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            statusBar
            if let s = model.session {
                if s.ended || s.summary != nil {
                    InkSegmented(options: ["逐字稿", "整理"], selection: $tab).padding(.top, 14)
                }
                content(s)
            } else {
                emptyState
            }
            InkRule()
            bottomBar
        }
        .task {
            // Launch argument for CI screenshots: -aurinkMeetingDemo 1 (transcript) or 2 (summary).
            let mode = UserDefaults.standard.integer(forKey: "aurinkMeetingDemo")
            guard mode > 0, model.session == nil else { return }
            await model.runDemo()
            tab = mode == 2 ? 1 : 0
        }
    }

    private var statusBar: some View {
        HStack {
            HStack(spacing: 9) {
                if model.running { PulseDot() }
                Text(model.running ? "會議記錄中" : (model.session == nil ? "會議模式" : (model.session?.ended == true ? "已結束" : "已暫停")))
                    .font(AFont.sans(12, .medium)).tracking(3)
            }
            Spacer()
            Text(MeetingFormat.clock(model.elapsed)).font(AFont.mono(11))
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .overlay(Rectangle().stroke(Palette.ink, lineWidth: 1))
        .padding(.top, 16)
    }

    @ViewBuilder private func content(_ s: MeetingSession) -> some View {
        if s.isDemo { MonoCaption(text: "示範內容 · 不是真實錄音", color: Palette.ink).padding(.top, 10) }
        if let e = model.error { Text(e).font(AFont.sans(12.5)).foregroundStyle(Palette.ink).padding(.top, 10) }
        if (s.ended || s.summary != nil) && tab == 1 { summaryView(s) } else { transcript(s) }
    }

    private func transcript(_ s: MeetingSession) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if s.segments.isEmpty {
                        Text("等待語音…").font(AFont.sans(13.5)).foregroundStyle(Palette.grey)
                    }
                    ForEach(s.segments) { line in
                        let live = line.id == s.segments.last?.id && model.running
                        HStack(alignment: .top, spacing: 12) {
                            Text(MeetingFormat.initial(line.speaker)).font(AFont.serif(13))
                                .frame(width: 30, height: 30)
                                .foregroundStyle(live ? Color.white : Palette.ink)
                                .background(Circle().fill(live ? Palette.ink : Color.clear))
                                .overlay(Circle().stroke(Palette.ink, lineWidth: 1.5))
                            VStack(alignment: .leading, spacing: 5) {
                                MonoCaption(text: "\(line.speaker) · \(MeetingFormat.clock(line.start))", tracking: 2.2)
                                Text(line.text)
                                    .font(live ? AFont.serif(15.5, .semibold) : AFont.sans(13.5))
                                    .lineSpacing(6).foregroundStyle(Palette.ink)
                            }
                        }
                        .id(line.id)
                    }
                }
                .padding(.vertical, 22).frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: s.segments.count) {
                if let last = s.segments.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
            }
        }
    }

    private func summaryView(_ s: MeetingSession) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if model.diarizing { Text("標記說話人…").font(AFont.sans(13.5)).foregroundStyle(Palette.grey) }
                if model.summarizing { Text("整理中…").font(AFont.sans(13.5)).foregroundStyle(Palette.grey) }
                if let e = model.error { Text(e).font(AFont.sans(12.5)).foregroundStyle(Palette.ink) }
                if let sum = s.summary {
                    block("概要") { Text(sum.overview).font(AFont.sans(13.5)).lineSpacing(6) }
                    block("決議") {
                        if sum.decisions.isEmpty { Text("(無)").font(AFont.sans(13.5)).foregroundStyle(Palette.grey) }
                        ForEach(sum.decisions, id: \.self) { d in
                            Text(d).font(AFont.serif(14.5, .semibold)).lineSpacing(5)
                        }
                    }
                    block("待辦") {
                        if sum.actions.isEmpty { Text("(無)").font(AFont.sans(13.5)).foregroundStyle(Palette.grey) }
                        ForEach(sum.actions) { a in
                            Button { model.toggleAction(a.id) } label: {
                                HStack(alignment: .top, spacing: 10) {
                                    Rectangle().stroke(Palette.ink, lineWidth: 1.5).frame(width: 14, height: 14)
                                        .overlay { if a.done { Rectangle().fill(Palette.ink).frame(width: 8, height: 8) } }
                                        .padding(.top, 3)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(a.text).font(AFont.sans(13.5)).lineSpacing(5)
                                            .strikethrough(a.done).multilineTextAlignment(.leading)
                                        if let o = a.owner { MonoCaption(text: o, tracking: 1.5) }
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .foregroundStyle(Palette.ink)
            .padding(.vertical, 22).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func block<C: View>(_ title: String, @ViewBuilder _ body: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            MonoCaption(text: title, tracking: 3)
            InkRule(color: Palette.hairline)
            body()
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 16) {
            Spacer()
            Text("開始一場會議").font(AFont.serif(26))
            Text("長時間錄音,自動分段,結束後整理概要、決議與待辦,可匯出。需要先在「設定 → 本地模型」下載語音模型。")
                .font(AFont.sans(13.5)).lineSpacing(6).foregroundStyle(Palette.grey)
            if let e = model.error { Text(e).font(AFont.sans(12.5)).foregroundStyle(Palette.ink) }
            #if os(macOS)
            HStack(spacing: 8) {
                InkSwitch(isOn: $settings.meetingSystemAudio)
                Text("同時錄系統聲音(會議裡對方的聲音),需要「螢幕錄製」權限")
                    .font(AFont.sans(10.5, .light)).foregroundStyle(Palette.grey)
            }
            #endif
            HStack(spacing: 8) {
                InkSwitch(isOn: $settings.meetingDiarization)
                Text("結束時分辨不同說話人(面對面會議),需在「設定 → 本地模型」下載說話人分離模型")
                    .font(AFont.sans(10.5, .light)).foregroundStyle(Palette.grey)
            }
            if !model.store.sessions.isEmpty {
                MonoCaption(text: "過往會議", tracking: 3).padding(.top, 8)
                ForEach(model.store.sessions.prefix(5)) { m in
                    Button { model.open(m); tab = m.summary == nil ? 0 : 1 } label: {
                        HStack {
                            Text(m.title).font(AFont.sans(13.5)).lineLimit(1)
                            Spacer()
                            MonoCaption(text: MeetingFormat.clock(m.duration))
                        }
                    }
                    .buttonStyle(.plain).foregroundStyle(Palette.ink)
                }
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var bottomBar: some View {
        HStack(spacing: 18) {
            if let s = model.session {
                MonoCaption(text: "說話者 \(model.speakerCount) 位 · \(s.segments.count) 段", tracking: 1.5)
            } else {
                MonoCaption(text: "尚未開始", tracking: 1.5)
            }
            Spacer()
            if let s = model.session {
                if s.ended {
                    if let url = try? MeetingExport.writeFile(s) {
                        ShareLink(item: url) { barLabel("匯出") }.buttonStyle(.plain)
                    }
                    barButton("新會議") { model.end(save: true); tab = 0 }
                } else {
                    barButton(model.running ? "暫停" : "繼續") { model.running ? model.pause() : { Task { await model.resume() } }() }
                    barButton("結束並整理") { Task { await model.finish(); tab = 1 } }
                }
            } else {
                barButton("示範") { Task { await model.runDemo(); tab = 1 } }
                barButton("開始") { model.start() }
            }
        }
        .padding(.top, 12)
        // Room under the bar: on iOS the tab bar sits right below and the labels were
        // being clipped at the descenders.
        .padding(.bottom, 12)
    }

    private func barLabel(_ t: String) -> some View {
        Text(t).font(AFont.mono(9)).tracking(1.5).foregroundStyle(Palette.ink)
    }

    private func barButton(_ t: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { barLabel(t) }.buttonStyle(.plain)
    }
}
