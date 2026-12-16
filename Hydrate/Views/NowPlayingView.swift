//
//  NowPlayingView.swift
//  Hydrate
//
//  Created by Mark Chan on 2025/4/30.
//

import AVKit
import Combine
import SwiftUI
import LyricsUI
import MediaPlayer
import AVFoundation

struct NowPlayingView: View {
    let transition: PlayerSheetTransition
    @State private var artwork: CGImage?
    @AppStorage("NowPlayingShowsLyrics") private var showsLyrics = false
    @State private var showsQueue = false
    @State private var pageMotion = PlayerPageMotion()
    @State private var controlsHeight: CGFloat = 330
    
    var body: some View {
        GeometryReader { geometry in
            let available = geometry.size.height - controlsHeight
            let expanded = !showsLyrics && !showsQueue && available >= 220
            let side = max(0, min(geometry.size.width - 64, available - 110))
            ZStack(alignment: .top) {
                _NowPlayingContentView(
                    showsLyrics: $showsLyrics,
                    isShowingQueue: $showsQueue,
                    playbackControlsHeight: $controlsHeight,
                    pageMotion: $pageMotion,
                    lyricTravel: available >= 220 ? side + 144 : 0
                )
                .padding(.top, 91)
                _NowPlayingHeaderView(
                    transition: transition,
                    pageMotion: pageMotion,
                    artworkSize: expanded ? side : nil,
                    artwork: $artwork
                )
            }
        }
        .ignoresSafeArea(edges: .bottom)
        .environment(\.colorScheme, .dark)
        .background(PlayerSheetPresentation(transition: transition).allowsHitTesting(false))
        .background {
            ArtworkBackground(
                artwork: artwork,
                behindLyrics: showsLyrics && !showsQueue,
                audioTap: AudioPlayer.shared.isPlaying ? AudioPlayer.shared.audioTap : nil
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .presentationBackground(.clear)
    }
}

private struct PlayerPageMotion {
    static let movement = Animation.spring(response: 0.31, dampingFraction: 0.98)
    
    var activeChange: UUID?
    var interrupted = false
    
    func fade(for layer: Layer, visible: Bool) -> Animation {
        if !visible {
            return .easeInOut(duration: layer == .compactTitle ? 0.09 : 0.16)
        }
        if interrupted {
            switch layer {
            case .compactTitle: return .easeInOut(duration: 0.11).delay(0.09)
            case .coverTitle: return .easeInOut(duration: 0.14).delay(0.045)
            case .lyrics: return .easeInOut(duration: 0.16)
            }
        }
        return .easeInOut(duration: layer == .lyrics ? 0.22 : 0.17)
            .delay(layer == .compactTitle ? 0.20 : 0.15)
    }
    
    enum Layer {
        case compactTitle, coverTitle, lyrics
    }
}

// Sample the same spring for each layer, including content inserted mid-flight.
private struct PageOffset: ViewModifier, Animatable {
    var y: CGFloat
    
    var animatableData: CGFloat {
        get { y }
        set { y = newValue }
    }
    
    func body(content: Content) -> some View {
        content.offset(y: y)
    }
}

// Retarget the artwork and its inset together when a page change interrupts playback zoom.
private struct CoverFrame: ViewModifier, Animatable {
    var side: CGFloat
    var inset: CGFloat
    
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(side, inset) }
        set { (side, inset) = (newValue.first, newValue.second) }
    }
    
    func body(content: Content) -> some View {
        let size = max(0, side - inset * 2)
        content
            .frame(width: size, height: size)
            .frame(width: side, height: side)
    }
}

private struct PlayerPageLayer<Content: View>: View {
    let layer: PlayerPageMotion.Layer
    let visible: Bool
    let motion: PlayerPageMotion
    @ViewBuilder let content: () -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    
    var body: some View {
        ZStack {
            if visible || motion.activeChange != nil {
                content().transition(.identity)
            }
        }
        .opacity(visible ? 1 : 0)
        .animation(reduceMotion ? nil : motion.fade(for: layer, visible: visible), value: visible)
        .allowsHitTesting(visible)
        .accessibilityHidden(!visible)
    }
}

private struct _NowPlayingHeaderView: View {
    let transition: PlayerSheetTransition
    let pageMotion: PlayerPageMotion
    let artworkSize: CGFloat?
    @Binding var artwork: CGImage?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss
    @AppStorage("AccountToken") private var accountToken = ""
    @State private var audioPlayer = AudioPlayer.shared
    var body: some View {
        let expanded = artworkSize != nil
        let side = artworkSize ?? 72
        let isPlaying = audioPlayer.isPlaying
        let inset = expanded && !isPlaying ? side * 0.135 : 0
        let playbackZoom = Animation.spring(response: 0.53, dampingFraction: isPlaying ? 0.61 : 0.87)
        VStack(spacing: 8) {
            HStack {
                Spacer()
                Capsule()
                    .fill(Color(UIColor.tertiaryLabel))
                    .frame(width: 60, height: 4)
                Spacer()
            }
            .allowsHitTesting(false)
            if let nowPlayingWork = audioPlayer.media?.sourceWork {
                ZStack(alignment: .topLeading) {
                    PlayerCover(
                        transition: transition,
                        url: nowPlayingWork.mainCoverUrl,
                        isThumbnail: false
                    ) { image in
                        Task { @MainActor in
                            guard audioPlayer.media?.sourceWork.mainCoverUrl == nowPlayingWork.mainCoverUrl else { return }
                            artwork = image?.cgImage
                        }
                    }
                    .modifier(CoverFrame(side: side, inset: inset))
                    .shadow(color: .black.opacity(expanded && isPlaying ? 0.22 : 0), radius: 18, y: 10)
                    .animation(reduceMotion || !expanded ? nil : playbackZoom, value: isPlaying)
                    .modifier(PageOffset(y: expanded ? 14 : 0))
                    ZStack {
                        PlayerPageLayer(layer: .coverTitle, visible: expanded, motion: pageMotion) {
                            metadata(for: nowPlayingWork, expanded: true)
                        }
                        PlayerPageLayer(layer: .compactTitle, visible: !expanded, motion: pageMotion) {
                            metadata(for: nowPlayingWork, expanded: false)
                                .padding(.leading, 84)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 72)
                    .modifier(PageOffset(y: expanded ? side + 45 : 0))
                }
            }
        }
        .padding(.top, 7)
        .padding(.horizontal, 32)
    }
    
    private func metadata(for nowPlayingWork: Work, expanded: Bool) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(nowPlayingWork.title)
                    .font(.system(size: expanded ? 20 : 16, weight: .semibold))
                    .marquee()
                Menu {
                    ForEach(nowPlayingWork.vas, id: \.self) { va in
                        Button(action: {
                            performSearchSubject.send("$va:\(va.name)$")
                            dismiss()
                        }, label: {
                            Label(va.name, systemImage: "magnifyingglass")
                        })
                    }
                } label: {
                    Text(nowPlayingWork.vas.map { $0.name }.joined(separator: "/"))
                        .font(.system(size: expanded ? 18 : 14))
                        .foregroundStyle(.white)
                        .opacity(0.6)
                        .marquee()
                }
            }
            .marqueeGroup()
            if !accountToken.isEmpty {
                StarButton(isStarred: $audioPlayer.isStarred) {
                    if !audioPlayer.isStarred {
                        Networking.requestJSON(
                            "https://api.asmr.one/api/review",
                            method: .put,
                            parameters: [
                                "work_id": nowPlayingWork.id,
                                "rating": 5,
                                "review_text": nil,
                                "progress": nil
                            ],
                            headers: globalRequestHeaders
                        ) { _, _ in }
                    } else {
                        Networking.requestJSON(
                            "https://api.asmr.one/api/review?work_id=\(nowPlayingWork.id)",
                            method: .delete,
                            headers: globalRequestHeaders
                        ) { _, _ in }
                    }
                    audioPlayer.isStarred.toggle()
                }
            }
            Menu {
                nowPlayingWork.contextActions
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(6)
            }
            .menuStyle(.button)
            .buttonStyle(.bordered)
            .buttonBorderShape(.circle)
            .padding(.horizontal, -10)
        }
    }
}

private struct _NowPlayingContentView: View {
    @Binding var showsLyrics: Bool
    @Binding var isShowingQueue: Bool
    @Binding var playbackControlsHeight: CGFloat
    @Binding var pageMotion: PlayerPageMotion
    let lyricTravel: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(SceneDelegate.self) private var sceneDelegate
    @State private var audioPlayer = AudioPlayer.shared
    @State private var playbackTime = AudioPlayer.shared.currentTime
    @State private var isShowingControls = false
    @State private var isScrubbing = false
    @State private var controlMenuDismissTimer: Timer?
    @State private var isVolumeDraging = false
    @State private var volumeView = MPVolumeView()
    @State private var volumeDragingNewValue = Double(AVAudioSession.sharedInstance().outputVolume)
    @State private var volumeObserver: NSKeyValueObservation?
    @State private var bluetoothOutputDevice: AVAudioSessionPortDescription?
    var body: some View {
        VStack {
            if let media = audioPlayer.media {
                ZStack {
                    if isShowingQueue {
                        NowPlayingQueueView()
                            .padding(.bottom, playbackControlsHeight)
                            .mask(topFade)
                    } else {
                        PlayerPageLayer(layer: .lyrics, visible: showsLyrics, motion: pageMotion) {
                            lyricPage(for: media)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .modifier(PageOffset(y: showsLyrics || reduceMotion ? 0 : lyricTravel))
                        .mask(controlsFade)
                        .blendMode(.plusLighter)
                    }
                    playbackControls
                }
                .navigationTitle(media.sourceWork.title)
                .onTapGesture { location in
                    guard showsLyrics && !isShowingQueue else { return }
                    if location.y > sceneDelegate.keyWindowBounds.height / 2 {
                        isShowingControls = true
                        resetMenuDismissTimer()
                    } else {
                        isShowingControls = false
                    }
                }
            } else {
                Text("未在播放")
            }
        }
        .onAppear {
            if !isScrubbing {
                playbackTime = audioPlayer.pendingLyricTime ?? audioPlayer.currentTime
            }
            isShowingControls = true
            resetMenuDismissTimer()
            UIApplication.shared.isIdleTimerDisabled = true
            updateSystemVolumeViewVisibility(areControlsVisible)
            volumeObserver = AVAudioSession.sharedInstance().observe(\.outputVolume, options: .new) { _, observedValue in
                guard let newValue = observedValue.newValue else { return }
                
                Task { @MainActor in
                    if !isVolumeDraging {
                        withAnimation(.easeOut(duration: 0.2)) {
                            volumeDragingNewValue = Double(newValue)
                        }
                    }
                }
            }
            updateBluetoothOutputDevice()
        }
        .onDisappear {
            controlMenuDismissTimer?.invalidate()
            UIApplication.shared.isIdleTimerDisabled = false
            volumeObserver = nil
            volumeView.removeFromSuperview()
        }
        .onChange(of: areControlsVisible) { _, areControlsVisible in
            updateSystemVolumeViewVisibility(areControlsVisible)
        }
        .onChange(of: audioPlayer.isPlaying) { _, isPlaying in
            if isPlaying && areControlsVisible {
                resetMenuDismissTimer()
            } else if !isPlaying {
                controlMenuDismissTimer?.invalidate()
            }
        }
        .onReceive(audioPlayer._player.periodicTimePublisher()) { _ in
            guard !isScrubbing else { return }
            let time = audioPlayer.pendingLyricTime ?? audioPlayer.currentTime
            guard time.isFinite else { return }
            if time - playbackTime >= 0.3 || time < playbackTime {
                playbackTime = time
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { _ in
            updateBluetoothOutputDevice()
        }
    }
    
    @ViewBuilder
    private func lyricPage(for media: NowPlayingInfo) -> some View {
        if let lyrics = media.lyrics, !lyrics.isEmpty {
            timedLyrics(lyrics)
        } else if let transcriptions = audioPlayer.transcriptions {
            if let lyrics = transcriptions.asLyrics() {
                timedLyrics(lyrics, translations: transcriptions.asLyricTranslations())
            } else {
                TranscriptionTextView(transcriptions: transcriptions)
                    .mask(topFade)
            }
        } else {
            Text("文本不可用")
        }
    }
    
    private func changePage(_ update: () -> Void) {
        let change = UUID()
        withAnimation(reduceMotion ? nil : PlayerPageMotion.movement) {
            pageMotion.interrupted = pageMotion.activeChange != nil
            pageMotion.activeChange = change
            update()
        } completion: {
            guard pageMotion.activeChange == change else { return }
            pageMotion.activeChange = nil
        }
        resetMenuDismissTimer()
    }
    
    private var playbackControls: some View {
        let visible = areControlsVisible
        let isOffscreen = !visible && !reduceMotion
        // Keep the expanded height stable for the queue and the lyric mask.
        return VStack(spacing: 12) {
            PlaybackScrubber(
                audioPlayer: audioPlayer,
                playbackTime: $playbackTime,
                isScrubbing: $isScrubbing
            )
            .padding(.bottom, 16)
            .offset(y: isOffscreen ? 248 : 0)
            HStack {
                Spacer()
                Button(action: {
                    audioPlayer.seek(to: audioPlayer.currentTime - 10)
                    resetMenuDismissTimer()
                }, label: {
                    Image(systemName: "10.arrow.trianglehead.counterclockwise")
                        .font(.system(size: 30))
                })
                .buttonStyle(ControlButtonStyle())
                .frame(width: 50, height: 50)
                Button(action: {
                    if audioPlayer.isPlaying {
                        audioPlayer.pause()
                    } else {
                        audioPlayer.play()
                    }
                    resetMenuDismissTimer()
                }, label: {
                    Image(systemName: audioPlayer.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 45))
                        .contentTransition(.symbolEffect(.replace.downUp, options: .speed(4)))
                })
                .buttonStyle(ControlButtonStyle())
                .frame(width: 75, height: 75)
                .padding(.horizontal, 40)
                Button(action: {
                    audioPlayer.seek(to: audioPlayer.currentTime + 10)
                    resetMenuDismissTimer()
                }, label: {
                    Image(systemName: "10.arrow.trianglehead.clockwise")
                        .font(.system(size: 30))
                })
                .buttonStyle(ControlButtonStyle())
                .frame(width: 50, height: 50)
                Spacer()
            }
            .padding(.horizontal, 5)
            .padding(.bottom, 27)
            .offset(y: isOffscreen ? 222 : 0)
            HStack {
                Image(systemName: "speaker.fill")
                    .font(.system(size: 14))
                    .opacity(0.6)
                Slider(value: systemVolumeBinding) { isEditing in
                    isVolumeDraging = isEditing
                }
                .sliderThumbVisibility(.hidden)
                .tint(.white.opacity(isVolumeDraging ? 1 : 0.54))
                Image(systemName: "speaker.wave.3.fill")
                    .font(.system(size: 14))
                    .opacity(0.6)
            }
            .scaleEffect(isVolumeDraging ? 1.05 : 1)
            .padding(.horizontal, 34)
            .padding(.bottom, 8)
            .animation(.easeOut(duration: 0.2), value: isVolumeDraging)
            .offset(y: isOffscreen ? 196 : 0)
            HStack {
                Spacer()
                Button {
                    changePage {
                        showsLyrics = isShowingQueue || !showsLyrics
                        isShowingQueue = false
                        isShowingControls = true
                    }
                } label: {
                    let selected = showsLyrics && !isShowingQueue
                    Image(systemName: "quote.bubble")
                        .font(.system(size: 20))
                        .foregroundStyle(selected ? .black : .white.opacity(0.6))
                        .frame(width: 35, height: 30)
                        .background(selected ? .white.opacity(0.9) : .clear, in: .rect(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(showsLyrics && !isShowingQueue ? "显示封面" : "显示歌词")
                .accessibilityAddTraits(showsLyrics && !isShowingQueue ? .isSelected : [])
                Spacer()
                PlaybackRoutePicker(usesBluetooth: bluetoothOutputDevice != nil)
                    .frame(width: 50, height: 30)
                Spacer()
                Button {
                    changePage {
                        isShowingQueue.toggle()
                    }
                } label: {
                    Image(systemName: "list.bullet")
                        .foregroundStyle(isShowingQueue ? .black : .white.opacity(0.6))
                        .frame(width: 35, height: 30)
                        .background(isShowingQueue ? .white.opacity(0.9) : .clear, in: .rect(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .font(.system(size: 20))
                .frame(width: 35, height: 30)
                .accessibilityLabel(isShowingQueue ? String(localized: "隐藏播放列表") : String(localized: "显示播放列表"))
                .accessibilityAddTraits(isShowingQueue ? .isSelected : [])
                Spacer()
            }
            .offset(y: isOffscreen ? 100 : 0)
            HStack {
                Spacer()
                Text(bluetoothOutputDevice?.portName ?? "")
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                    .opacity(0.6)
                Spacer()
            }
            .fixedSize(horizontal: false, vertical: true)
            .offset(y: isOffscreen ? 100 : 0)
        }
        .padding(.bottom, 39)
        .onGeometryChange(for: CGFloat.self) { geometry in
            geometry.size.height
        } action: { height in
            playbackControlsHeight = height
        }
        .animation(.spring(response: 0.36, dampingFraction: 1), value: visible)
        .opacity(visible ? 1 : 0)
        .animation(.spring(response: visible ? 0.38 : 0.18, dampingFraction: 1), value: visible)
        .allowsHitTesting(visible)
        .accessibilityHidden(!visible)
        .frame(maxHeight: .infinity, alignment: .bottom)
        .ignoresSafeArea()
    }
    
    private var controlsFade: some View {
        let visible = areControlsVisible
        return GeometryReader { geometry in
            let height = geometry.size.height
            let covered = min(playbackControlsHeight - 8, height * 0.65)
            let fade = min(showsLyrics ? 180 : 16, (height - covered) * 0.5)
            VStack(spacing: 0) {
                Color.black.frame(height: height)
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: fade)
            }
            .offset(y: visible || reduceMotion ? -(covered + fade) : 0)
            .background(Color.black.opacity(reduceMotion && !visible ? 1 : 0))
            .animation(.spring(response: visible ? 0.205 : 0.35, dampingFraction: 1), value: visible)
        }
    }
    
    private var topFade: LinearGradient {
        .init(
            stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.1)],
            startPoint: .top,
            endPoint: .bottom
        )
    }
    
    var alwaysShowControls: Bool {
        !showsLyrics || isShowingQueue
            || (audioPlayer.media?.lyrics == nil && audioPlayer.transcriptions?.contains { $0._timeRange != nil } != true)
    }
    var areControlsVisible: Bool {
        isShowingControls || alwaysShowControls
    }
    var systemVolumeBinding: Binding<Double> {
        Binding {
            volumeDragingNewValue
        } set: { newValue in
            volumeDragingNewValue = newValue
            setSystemVolume(newValue)
        }
    }
    
    private func timedLyrics(
        _ lyrics: [ClosedRange<Double>: String],
        translations: [ClosedRange<Double>: String] = [:]
    ) -> some View {
        TimedLyrics(
            lyrics: lyrics,
            translations: translations,
            audioPlayer: audioPlayer,
            playbackTime: $playbackTime,
            isScrubbing: $isScrubbing,
            onControlsVisibilityChange: setControlsVisible
        )
    }
    
    private func updateSystemVolumeViewVisibility(_ isVisible: Bool) {
        guard isVisible else {
            volumeView.removeFromSuperview()
            return
        }
        guard let window = sceneDelegate.windowScene?.keyWindow else { return }
        
        if volumeView.superview !== window {
            volumeView.removeFromSuperview()
            volumeView.setVolumeThumbImage(UIImage(), for: .normal)
            volumeView.setVolumeThumbImage(UIImage(), for: .highlighted)
            volumeView.setMinimumVolumeSliderImage(UIImage(), for: .normal)
            volumeView.setMaximumVolumeSliderImage(UIImage(), for: .normal)
            volumeView.frame = CGRect(
                x: 0,
                y: window.bounds.maxY - 1,
                width: window.bounds.width,
                height: 1
            )
            volumeView.autoresizingMask = [.flexibleWidth, .flexibleTopMargin]
            window.addSubview(volumeView)
            volumeView.layoutIfNeeded()
            
            for routeButton in volumeView.subviews.compactMap({ $0 as? UIButton }) {
                routeButton.isHidden = true
            }
        }
    }
    
    private func setSystemVolume(_ value: Double) {
        guard let slider = volumeView.subviews.first(where: { $0 is UISlider }) as? UISlider else {
            return
        }
        
        slider.value = Float(value)
        slider.sendActions(for: .valueChanged)
    }
    
    private func updateBluetoothOutputDevice() {
        let session = AVAudioSession.sharedInstance()
        var didSetNewDevice = false
        for output in session.currentRoute.outputs {
            if output.portType == .bluetoothA2DP
                || output.portType == .bluetoothHFP
                || output.portType == .bluetoothLE {
                bluetoothOutputDevice = output
                didSetNewDevice = true
                break
            }
        }
        if !didSetNewDevice {
            bluetoothOutputDevice = nil
        }
    }
    
    struct WaitingDotsView: View {
        var startTime: Double
        var endTime: Double
        @Binding var currentTime: Double
        @State var dot1Opacity = 0.2
        @State var dot2Opacity = 0.2
        @State var dot3Opacity = 0.2
        @State var scale: CGFloat = 1
        @State var isVisible = false
        @State var verticalPadding: CGFloat = -15
        var body: some View {
            HStack {
                HStack(spacing: 8) {
                    Circle()
                        .fill(Color.white)
                        .opacity(dot1Opacity)
                        .frame(width: 12, height: 12)
                    Circle()
                        .fill(Color.white)
                        .opacity(dot2Opacity)
                        .frame(width: 12, height: 12)
                    Circle()
                        .fill(Color.white)
                        .opacity(dot3Opacity)
                        .frame(width: 12, height: 12)
                }
                .padding(.horizontal, 5)
                .scaleEffect(scale)
                Spacer(minLength: 5)
            }
            .padding(.vertical, verticalPadding)
            .opacity(isVisible ? 1.0 : 0.0100000002421438702673861521)
            .onAppear {
                withAnimation(.easeInOut(duration: 2.0).repeatForever()) {
                    if scale > 1.0 {
                        scale = 1.0
                    } else {
                        scale = 1.2
                    }
                }
            }
            .onChange(of: currentTime) {
                if _fastPath(!isVisible) {
                    isVisible = currentTime >= startTime + 0.2 && currentTime <= endTime
                }
                if currentTime >= startTime && currentTime <= endTime
                    && dot1Opacity == 0.2 && dot2Opacity == 0.2 && dot3Opacity == 0.2 {
                    if #available(watchOS 10, *) {
                        let pieceTime = (endTime - startTime - 1.0) / 3.0
                        withAnimation(.linear(duration: pieceTime)) {
                            dot1Opacity = 1.0
                        } completion: {
                            withAnimation(.linear(duration: pieceTime)) {
                                dot2Opacity = 1.0
                            } completion: {
                                withAnimation(.linear(duration: pieceTime)) {
                                    dot3Opacity = 1.0
                                } completion: {
                                    withAnimation(.easeInOut(duration: 0.6)) {
                                        scale = 1.3
                                    } completion: {
                                        withAnimation(.easeInOut(duration: 0.3)) {
                                            scale = 0.02
                                            dot1Opacity = 0.02
                                            dot2Opacity = 0.02
                                            dot3Opacity = 0.02
                                        } completion: {
                                            isVisible = false
                                            Task {
                                                try? await Task.sleep(for: .seconds(0.5))
                                                dot1Opacity = 0.2
                                                dot2Opacity = 0.2
                                                dot3Opacity = 0.2
                                                scale = 1
                                                withAnimation(.easeInOut(duration: 2.0).repeatForever()) {
                                                    scale = 1.2
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    } else {
                        withAnimation(.linear(duration: endTime - startTime)) {
                            dot1Opacity = 1.0
                            dot2Opacity = 1.0
                            dot3Opacity = 1.0
                        }
                        Task {
                            try? await Task.sleep(for: .seconds(endTime - startTime))
                            isVisible = false
                            try? await Task.sleep(for: .seconds(0.5))
                            dot1Opacity = 0.2
                            dot2Opacity = 0.2
                            dot3Opacity = 0.2
                            scale = 1
                        }
                    }
                }
            }
            .onChange(of: isVisible) {
                if isVisible {
                    withAnimation(.easeOut(duration: 0.3)) {
                        verticalPadding = 0
                    }
                } else {
                    withAnimation(.easeOut) {
                        verticalPadding = -15
                    }
                }
            }
        }
    }
    
    func resetMenuDismissTimer() {
        controlMenuDismissTimer?.invalidate()
        guard audioPlayer.isPlaying else { return }
        
        controlMenuDismissTimer = .scheduledTimer(withTimeInterval: 4.0, repeats: false) { _ in
            Task { @MainActor in
                guard audioPlayer.isPlaying else { return }
                
                if !isScrubbing && !isVolumeDraging {
                    isShowingControls = false
                } else {
                    resetMenuDismissTimer()
                }
            }
        }
    }
    
    func setControlsVisible(_ isVisible: Bool) {
        isShowingControls = isVisible
        if isVisible {
            resetMenuDismissTimer()
        } else {
            controlMenuDismissTimer?.invalidate()
        }
    }
}

private struct TimedLyrics: View {
    let lyrics: [ClosedRange<Double>: String]
    let translations: [ClosedRange<Double>: String]
    let audioPlayer: AudioPlayer
    @Binding var playbackTime: Double
    @Binding var isScrubbing: Bool
    let onControlsVisibilityChange: (Bool) -> Void
    
    var body: some View {
        LyricsView(
            lyrics: lyrics,
            translations: translations,
            player: audioPlayer._player,
            scrubbingTime: isScrubbing ? playbackTime : nil,
            pendingSeekTime: { audioPlayer.pendingLyricTime },
            onSeek: { time in
                audioPlayer.seekPrecisely(to: time, startPlayback: true)
                playbackTime = time
            },
            onControlsVisibilityChange: onControlsVisibilityChange
        )
    }
}

private struct PlaybackScrubber: View {
    let audioPlayer: AudioPlayer
    @Binding var playbackTime: Double
    @Binding var isScrubbing: Bool
    
    var body: some View {
        let duration = audioPlayer.audioDuration ?? 0
        VStack {
            Slider(value: $playbackTime, in: 0...duration) { isEditing in
                isScrubbing = isEditing
                if !isEditing {
                    audioPlayer.seekPrecisely(to: playbackTime)
                }
            }
            .sliderThumbVisibility(.hidden)
            .tint(.white.opacity(isScrubbing ? 1 : 0.48))
            HStack {
                Text(formattedTime(from: playbackTime))
                Spacer()
                Text(formattedTime(from: duration))
            }
            .font(.system(size: 11, weight: .semibold))
            .monospacedDigit()
            .opacity(isScrubbing ? 0.6 : 0.3)
            .padding(.top, -10)
        }
        .scaleEffect(isScrubbing ? 1.05 : 1)
        .padding(.horizontal, 32)
        .animation(.easeOut(duration: 0.2), value: isScrubbing)
    }
}

private struct PlaybackRoutePicker: UIViewRepresentable {
    let usesBluetooth: Bool
    
    func makeCoordinator() -> UIButton {
        let button = UIButton()
        let configuration = UIImage.SymbolConfiguration(pointSize: 20)
        button.setImage(UIImage(systemName: "airplay.audio", withConfiguration: configuration), for: .normal)
        button.setImage(UIImage(systemName: "airpods.pro", withConfiguration: configuration), for: .selected)
        return button
    }
    
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.tintColor = UIColor(white: 1, alpha: 0.6)
        picker.activeTintColor = picker.tintColor
        picker.setValue(context.coordinator, forKey: "customButton")
        return picker
    }
    
    func updateUIView(_ picker: AVRoutePickerView, context: Context) {
        if context.coordinator.isSelected != usesBluetooth {
            context.coordinator.isSelected = usesBluetooth
        }
    }
}

private struct TranscriptionTextView: View {
    var transcriptions: [AudioPlayer.Transcription]
    @State private var scrollPosition = ScrollPosition()
    var body: some View {
        ScrollView {
            HStack {
                VStack(alignment: .leading) {
                    ForEach(transcriptions) { transcription in
                        Text(transcription.attributedString)
                            .font(.system(size: 20, weight: .semibold))
                        if let translation = transcription.translation {
                            Text(translation)
                                .font(.system(size: 14))
                                .opacity(0.6)
                        }
                    }
                    Spacer()
                    .frame(height: 450)
                }
                Spacer(minLength: 10)
            }
            .padding()
            .padding(.top, 25)
        }
        .scrollPosition($scrollPosition)
        .onChange(of: transcriptions) {
            withAnimation {
                scrollPosition.scrollTo(edge: .bottom)
            }
        }
    }
}

private func formattedTime(from seconds: Double) -> String {
    guard seconds.isFinite else {
        return "0:00"
    }
    
    let totalSeconds = max(0, Int(seconds))
    let minutes = totalSeconds / 60
    let remainingSeconds = totalSeconds % 60
    
    guard totalSeconds >= 60 * 60 else {
        return String(format: "%d:%02d", minutes, remainingSeconds)
    }
    
    let hours = minutes / 60
    let remainingMinutes = minutes % 60
    return String(format: "%d:%02d:%02d", hours, remainingMinutes, remainingSeconds)
}

struct ControlButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        ZStack {
            Circle()
                .fill(Color.gray)
                .scaleEffect(configuration.isPressed ? 0.9 : 1)
                .opacity(configuration.isPressed ? 0.4 : 0.0100000002421438702673861521)
            configuration.label
                .scaleEffect(configuration.isPressed ? 0.9 : 1)
        }
    }
}
