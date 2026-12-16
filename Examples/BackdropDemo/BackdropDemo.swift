//
//  BackdropDemo.swift
//  BackdropDemo
//
//  Created by Closure on 12/14/26.
//

import Metal
import SwiftUI
import UniformTypeIdentifiers

@main
struct BackdropDemo: App {
    var body: some Scene {
        Window("歌词背景", id: "preview") {
            PreviewWindow()
        }
        .defaultSize(width: 980, height: 810)
    }
}

struct BackdropEffects: Equatable {
    static let all = Self(
        rotation: true, layers: true, shadow: true, saturation: true,
        blur: true, warp: true, highlight: true, lut: true
    )
    
    var rotation = false
    var layers = false
    var shadow = false
    var saturation = false
    var blur = false
    var warp = false
    var highlight = false
    var lut = false
}

private struct PreviewWindow: View {
    @State private var cover = Cover.sample
    @State private var effects = BackdropEffects()
    @State private var inspecting = true
    @State private var choosing = false
    @State private var playing = true
    @State private var dark = true
    @State private var failure: String?
    
    var body: some View {
        ZStack {
            Color(nsColor: .underPageBackgroundColor)
            MetalPreview(cover: cover, effects: effects, playing: playing, dark: dark, failure: $failure)
                .aspectRatio(402.0 / 874, contentMode: .fit)
                .clipShape(.rect(cornerRadius: 30, style: .continuous))
                .padding(24)
                .opacity(effects == .init() ? 0 : 1)
            if effects == .init() {
                cover.imageView
                    .scaledToFit()
                    .clipShape(.rect(cornerRadius: 16))
                    .padding(44)
            }
        }
        .frame(minWidth: 420, minHeight: 590)
        .inspector(isPresented: $inspecting) {
            Form {
                Section("封面") {
                    HStack(spacing: 12) {
                        cover.imageView
                            .frame(width: 66, height: 66)
                            .clipShape(.rect(cornerRadius: 8))
                        VStack(alignment: .leading, spacing: 7) {
                            Text(cover.name).lineLimit(1).truncationMode(.middle)
                            Button("更换图片…") { choosing = true }
                                .keyboardShortcut("o")
                        }
                    }
                    if cover.image !== Cover.sample.image {
                        Button("恢复示例封面") { cover = .sample }
                    }
                }
                Section {
                    Toggle("旋转与放大", isOn: $effects.rotation)
                    Toggle("多层叠图", isOn: $effects.layers)
                    Toggle("压暗", isOn: $effects.shadow)
                    Toggle("增强饱和度", isOn: $effects.saturation)
                    Toggle("高斯模糊", isOn: $effects.blur)
                    Toggle("网格变形", isOn: $effects.warp)
                    Toggle("柔光提亮", isOn: $effects.highlight)
                    Toggle("色彩查找表", isOn: $effects.lut)
                } header: {
                    HStack {
                        Text("效果")
                        Spacer()
                        Button("全关") { effects = .init() }.disabled(effects == .init())
                        Button("全开") { effects = .all }.disabled(effects == .all)
                    }
                    .buttonStyle(.link)
                }
                Section("预览") {
                    Toggle("深色模式", isOn: $dark)
                }
            }
            .formStyle(.grouped)
            .toggleStyle(.switch)
            .inspectorColumnWidth(min: 280, ideal: 310, max: 390)
        }
        .toolbar {
            Button(playing ? "暂停动画" : "播放动画", systemImage: playing ? "pause.fill" : "play.fill") {
                playing.toggle()
            }
            .disabled(!effects.rotation && !effects.warp)
            .keyboardShortcut(.space, modifiers: [])
            Button("检查器", systemImage: "sidebar.right") { inspecting.toggle() }
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.image]) { result in
            do {
                cover = try Cover(url: result.get())
            } catch {
                failure = error.localizedDescription
            }
        }
        .alert("预览出错", isPresented: .init(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("好") {}
        } message: {
            Text(failure ?? "")
        }
    }
}

private struct Cover {
    @MainActor static let sample: Cover = {
        let art = ZStack {
            LinearGradient(colors: [.indigo, .pink, .orange], startPoint: .top, endPoint: .bottom)
            Circle().fill(.yellow.gradient).frame(width: 340).offset(x: 72, y: -82)
            ForEach(0..<5) { i in
                Path { path in
                    path.move(to: .init(x: 0, y: 1024))
                    for x in stride(from: 0, through: 1024, by: 4) {
                        let y = 510 + Double(i * 95) + 82 * sin(Double(x) / 200 + Double(i) * 1.7)
                        path.addLine(to: .init(x: Double(x), y: y))
                    }
                    path.addLine(to: .init(x: 1024, y: 1024))
                }
                .fill(Color(hue: 0.53 + Double(i) * 0.035, saturation: 0.78, brightness: 0.77 - Double(i) * 0.13))
            }
            Text("D U S K").font(.system(size: 58, weight: .light)).tracking(14).foregroundStyle(.white).offset(y: -355)
        }
        .frame(width: 1024, height: 1024)
        return Cover(image: ImageRenderer(content: art).cgImage!, name: "Dusk")
    }()
    
    let image: CGImage
    let name: String
    
    private init(image: CGImage, name: String) {
        self.image = image
        self.name = name
    }
    
    init(url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceThumbnailMaxPixelSize: 2048,
                  kCGImageSourceCreateThumbnailWithTransform: true
              ] as CFDictionary) else { throw CocoaError(.fileReadCorruptFile) }
        let side = min(image.width, image.height)
        let crop = CGRect(x: (image.width - side) / 2, y: (image.height - side) / 2, width: side, height: side)
        guard let square = image.cropping(to: crop) else { throw CocoaError(.fileReadCorruptFile) }
        self.init(image: square, name: url.lastPathComponent)
    }
    
    var imageView: some View {
        Image(decorative: image, scale: 1).resizable()
    }
}

private struct MetalPreview: NSViewRepresentable {
    let cover: Cover
    let effects: BackdropEffects
    let playing: Bool
    let dark: Bool
    @Binding var failure: String?
    
    func makeNSView(context: Context) -> Surface {
        Surface()
    }
    
    func updateNSView(_ view: Surface, context: Context) {
        view.update(self)
    }
    
    static func dismantleNSView(_ view: Surface, coordinator: ()) {
        view.stop()
    }
    
    final class Surface: NSView {
        private let metal = CAMetalLayer()
        private var renderer: CompositeRenderer?
        private var artwork: MTLTexture?
        private var configuration: MetalPreview?
        private var loading: Task<Void, Never>?
        private var link: CADisplayLink?
        private var timestamp: CFTimeInterval?
        
        func update(_ input: MetalPreview) {
            let reload = configuration?.cover.image !== input.cover.image
            configuration = input
            if !reload {
                refresh()
                return
            }
            loading?.cancel()
            loading = Task { [weak self] in
                guard let device = MTLCreateSystemDefaultDevice() else {
                    input.failure = "请使用支持 Metal 的 Mac。"
                    return
                }
                if self?.renderer == nil {
                    guard let resources = await BackdropResources.make(device: device, format: .bgra8Unorm) else {
                        if !Task.isCancelled { input.failure = "请检查背景效果资源。" }
                        return
                    }
                    guard !Task.isCancelled, let self else { return }
                    metal.device = device
                    layer = metal
                    wantsLayer = true
                    renderer = CompositeRenderer(resources: resources, surface: metal)
                }
                let texture = await BackdropResources.texture(for: input.cover.image, device: device)
                guard !Task.isCancelled, let self else { return }
                guard let texture else { input.failure = "请选择其他图片。"; return }
                artwork = texture
                refresh()
            }
        }
        
        func stop() {
            loading?.cancel()
            link?.invalidate()
            link = nil
        }
        
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            refresh()
        }
        
        private func refresh() {
            link?.invalidate()
            link = nil
            timestamp = nil
            guard window != nil, artwork != nil, let configuration, configuration.effects != .init() else { return }
            metal.drawableSize = .init(width: 603, height: 1311)
            let display = displayLink(target: self, selector: #selector(drawFrame))
            display.preferredFrameRateRange = .init(minimum: 30, maximum: 60, preferred: 60)
            display.add(to: .main, forMode: .common)
            link = display
        }
        
        @objc private func drawFrame(_ display: CADisplayLink) {
            guard let configuration, let renderer, let artwork else { return }
            let effects = configuration.effects
            let running = configuration.playing && (effects.rotation || effects.warp)
            let delta = running ? Float(min(0.1, display.targetTimestamp - (timestamp ?? display.timestamp))) : 0
            let frame = CompositeRenderer.Frame(
                artwork: artwork, size: metal.drawableSize, scale: 3,
                behindLyrics: true, dark: configuration.dark, reduceMotion: false,
                elapsed: delta, ticks: delta * 60, levels: .zero, effects: effects
            )
            if renderer.submit(frame) {
                timestamp = display.targetTimestamp
                if !running {
                    display.invalidate()
                    link = nil
                }
            }
        }
    }
}
