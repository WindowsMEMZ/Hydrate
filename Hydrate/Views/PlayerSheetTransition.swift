//
//  PlayerSheetTransition.swift
//  Hydrate
//
//  Created by Closure on 12/13/26.
//

import SwiftUI

@MainActor
final class PlayerSheetTransition {
    weak var thumbnail: UIImageView?
    weak var artwork: UIImageView?
    
    var accessory: UIView? {
        guard let thumbnail else { return nil }
        return sequence(first: thumbnail as UIView, next: { $0.superview }).first {
            String(describing: type(of: $0)) == "_UITabAccessoryContainer"
        }
    }
}

struct PlayerCover: UIViewRepresentable {
    let transition: PlayerSheetTransition
    let url: String
    let isThumbnail: Bool
    var onLoad: ((UIImage?) -> Void)?
    
    func makeUIView(context: Context) -> UIImageView {
        let view = UIImageView()
        view.contentMode = .scaleAspectFill
        view.backgroundColor = .systemGray
        view.clipsToBounds = true
        view.layer.cornerCurve = .continuous
        if isThumbnail {
            transition.thumbnail = view
        } else {
            transition.artwork = view
        }
        return view
    }
    
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIImageView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
    
    func makeCoordinator() -> Coordinator {
        Coordinator()
    }
    
    func updateUIView(_ view: UIImageView, context: Context) {
        view.layer.cornerRadius = isThumbnail ? 8 : 12
        let coordinator = context.coordinator
        guard coordinator.url != url else { return }
        coordinator.url = url
        coordinator.task?.cancel()
        let placeholder = isThumbnail ? nil : transition.thumbnail?.image
        view.image = placeholder
        coordinator.task = Task { @MainActor [weak view] in
            let image: UIImage?
            if let url = URL(string: url) {
                image = try? await ArtworkLoader.image(for: url)
            } else {
                image = nil
            }
            guard !Task.isCancelled, let view else { return }
            view.image = image ?? placeholder
            onLoad?(view.image)
        }
    }
    
    static func dismantleUIView(_ uiView: UIImageView, coordinator: Coordinator) {
        coordinator.task?.cancel()
    }
    
    final class Coordinator {
        var url: String?
        var task: Task<Void, Never>?
    }
}

struct PlayerSheetPresentation: UIViewControllerRepresentable {
    let transition: PlayerSheetTransition
    
    func makeUIViewController(context: Context) -> Controller {
        let controller = Controller()
        controller.transition = transition
        return controller
    }
    
    func updateUIViewController(_ controller: Controller, context: Context) {}
    
    final class Controller: UIViewController {
        fileprivate var transition: PlayerSheetTransition?
        private var animation: PlayerSheetAnimation?
        
        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            guard let sheet = parent?.sheetPresentationController, parent?.isBeingPresented == true else { return }
            if sheet.responds(to: NSSelectorFromString("_setWantsFullScreen:")),
               sheet.responds(to: NSSelectorFromString("_setAllowsInteractiveDismissWhenFullScreen:")) {
                sheet.setValue(true, forKey: "wantsFullScreen")
                sheet.setValue(true, forKey: "allowsInteractiveDismissWhenFullScreen")
            }
            if !UIAccessibility.isReduceMotionEnabled, let bar = transition?.accessory,
               let window = bar.window, window.bounds.height > window.bounds.width,
               window.traitCollection.horizontalSizeClass == .compact {
                sheet.sourceView = bar
            }
        }
        
        override func viewIsAppearing(_ animated: Bool) {
            super.viewIsAppearing(animated)
            if parent?.isBeingPresented == true { begin(presenting: true) }
        }
        
        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            if parent?.isBeingDismissed == true { begin(presenting: false) }
        }
        
        private func begin(presenting: Bool) {
            guard !UIAccessibility.isReduceMotionEnabled, let transition,
                  let coordinator = transitionCoordinator, coordinator.isAnimated,
                  let presentation = parent?.sheetPresentationController,
                  let sheet = presentation.presentedView, let content = parent?.view else { return }
            animation?.stop()
            guard let effect = PlayerSheetAnimation(transition, sheet: sheet, content: content) else { return }
            animation = effect
            let immediate = !presenting && !coordinator.isInteractive
            if !presenting {
                effect.prepareDismissal(in: presentation, interactive: coordinator.isInteractive)
            }
            guard coordinator.animate(alongsideTransition: { _ in
                if immediate { effect.collapse(interactive: false) }
            }, completion: { [weak self] _ in
                effect.stop()
                if self?.animation === effect { self?.animation = nil }
            }) else {
                effect.stop()
                animation = nil
                return
            }
            if presenting { effect.expand() }
        }
    }
}

@MainActor
private final class PlayerSheetAnimation {
    private static let fadeKey = "playerContentFade"
    
    private let sheet: UIView
    private let content: UIView
    private let source: CGRect
    private let start: CGRect
    private let thumbnail: UIImageView
    private let artwork: UIImageView
    private let bar: UIView
    private let portal: UIView
    private let clip = CALayer()
    private let cover = UIImageView()
    private var isInstalled = false
    private var link: CADisplayLink?
    private var originalBackground: UIColor?
    private var material: PlayerSheetMaterial?
    private var originalResizing: UIView.AutoresizingMask?
    private var originalGroupOpacity = false
    
    init?(_ transition: PlayerSheetTransition, sheet: UIView, content: UIView) {
        guard let container = sheet.superview, let thumbnail = transition.thumbnail,
              let artwork = transition.artwork, let window = thumbnail.window, window === container.window,
              !thumbnail.bounds.isEmpty, !artwork.bounds.isEmpty, sheet.layer.mask == nil,
              sheet.bounds.width >= container.bounds.width - 1,
              container.bounds.height > container.bounds.width, let bar = transition.accessory else { return nil }
        self.sheet = sheet
        self.content = content
        self.thumbnail = thumbnail
        self.artwork = artwork
        self.bar = bar
        start = thumbnail.convert(thumbnail.bounds, to: container)
        source = bar.convert(bar.bounds, to: container)
        guard container.bounds.contains(source), source.minY > 0, let portal = Self.makePortal() else { return nil }
        self.portal = portal
    }
    
    private func install(in container: UIView) -> Bool {
        guard !isInstalled, artwork.isDescendant(of: content), content.isDescendant(of: sheet) else { return false }
        isInstalled = true
        originalBackground = sheet.backgroundColor
        if material == nil { sheet.backgroundColor = .clear }
        portal.setValue(material?.controls ?? bar, forKey: "sourceView")
        container.addSubview(portal)
        cover.image = artwork.image ?? thumbnail.image
        cover.backgroundColor = cover.image == nil ? .systemGray : .clear
        cover.contentMode = .scaleAspectFill
        cover.clipsToBounds = true
        cover.layer.cornerCurve = .continuous
        container.addSubview(cover)
        thumbnail.alpha = 0
        artwork.alpha = 0
        return true
    }
    
    func prepareDismissal(in presentation: UISheetPresentationController, interactive: Bool) {
        if interactive {
            let getter = NSSelectorFromString("_animationController")
            let addAnimations = NSSelectorFromString("addNoninteractiveAnimations:")
            guard presentation.responds(to: getter),
                  let animator = presentation.perform(getter)?.takeUnretainedValue() as? NSObject,
                  animator.responds(to: NSSelectorFromString("setSourceFrame:")),
                  animator.responds(to: addAnimations) else { return }
            animator.setValue(NSValue(cgRect: source), forKey: "sourceFrame")
            // Only UIKit's commit callback may detach the artwork from a tracked drag.
            let animations: @convention(block) () -> Void = { [weak self] in
                self?.collapse(interactive: true)
            }
            animator.perform(addAnimations, with: animations)
        }
        UIView.performWithoutAnimation {
            material = .init(presentation, container: bar, thumbnail: thumbnail)
        }
    }
    
    func collapse(interactive: Bool) {
        UIView.performWithoutAnimation {
            guard install(in: sheet) else { return }
            // Freeze SwiftUI's layout while the sheet itself shrinks to the accessory.
            originalResizing = content.autoresizingMask
            originalGroupOpacity = content.layer.allowsGroupOpacity
            content.autoresizingMask = []
            content.layer.allowsGroupOpacity = true
            portal.frame = .init(origin: .zero, size: source.size)
            cover.frame = artwork.convert(artwork.bounds, to: sheet)
            cover.layer.cornerRadius = artwork.layer.cornerRadius
        }
        guard isInstalled else { return }
        if !interactive {
            sheet.layer.cornerCurve = .continuous
            sheet.clipsToBounds = true
            sheet.layer.cornerRadius = source.height / 2
            sheet.frame = source
        }
        // Local coordinates inherit the sheet's release velocity and spring overshoot.
        cover.frame = start.offsetBy(dx: -source.minX, dy: -source.minY)
        cover.layer.cornerRadius = thumbnail.layer.cornerRadius
        // A nested UIView animation inherits the sheet's spring and can hold a partial tint until dismissal.
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.beginTime = content.layer.convertTime(CACurrentMediaTime(), from: nil) + 0.045
        fade.duration = 0.135
        fade.fillMode = .backwards
        fade.fromValue = 1
        fade.toValue = 0
        fade.timingFunction = .init(name: .easeInEaseOut)
        UIView.performWithoutAnimation {
            content.alpha = 0
            content.layer.add(fade, forKey: Self.fadeKey)
        }
    }
    
    func expand() {
        guard let container = sheet.superview, install(in: container) else { return }
        clip.backgroundColor = UIColor.black.cgColor
        clip.cornerCurve = .continuous
        sheet.layer.mask = clip
        render(offset: container.bounds.height)
        let link = CADisplayLink(target: self, selector: #selector(tick))
        let maximum = Float(container.window?.windowScene?.screen.maximumFramesPerSecond ?? 60)
        link.preferredFrameRateRange = .init(minimum: min(60, maximum), maximum: maximum, preferred: maximum)
        link.add(to: .main, forMode: .common)
        self.link = link
    }
    
    private static func makePortal() -> UIView? {
        guard let type = NSClassFromString("_UIPortalView") as? UIView.Type else { return nil }
        let portal = type.init()
        let settings = ["matchesPosition", "matchesTransform", "matchesAlpha", "hidesSourceView", "sourceView"]
        for key in settings {
            let setter = NSSelectorFromString("set" + key.prefix(1).uppercased() + key.dropFirst() + ":")
            guard portal.responds(to: setter) else { return nil }
        }
        portal.isUserInteractionEnabled = false
        portal.setValue(false, forKey: "matchesPosition")
        portal.setValue(false, forKey: "matchesTransform")
        portal.setValue(false, forKey: "matchesAlpha")
        portal.setValue(true, forKey: "hidesSourceView")
        return portal
    }
    
    @objc private func tick() {
        guard let container = sheet.superview, container.window != nil, artwork.isDescendant(of: sheet) else {
            stop()
            return
        }
        guard let layer = sheet.layer.presentation(), let root = container.layer.presentation() else { return }
        // UIKit may animate an intermediate layer rather than the presented view itself.
        render(offset: layer.convert(CGPoint.zero, to: root).y)
    }
    
    private func render(offset: CGFloat) {
        guard let container = sheet.superview else { return }
        let bounds = container.bounds
        let t = min(1, max(0, offset / bounds.height))
        let squared = t * t
        let y = offset - (bounds.height - source.minY) * squared * t
        let width = bounds.width + (source.width - bounds.width) * t
        let panel = CGRect(
            x: source.minX * t,
            y: y,
            width: width,
            height: max(source.height, bounds.height - (bounds.height - source.maxY) * squared - y)
        )
        let radius = 60 + (source.height / 2 - 60) * t
        let opacity = min(1, max(0, (0.5 - t) / 0.3))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        var mask = panel.offsetBy(dx: 0, dy: -y)
        mask.size.height += radius * max(0, 1 - t * 4)
        clip.frame = mask
        clip.cornerRadius = radius
        sheet.alpha = max(opacity, (1 - t) * 0.72)
        portal.frame = .init(origin: panel.origin, size: source.size)
        portal.alpha = 1 - opacity
        let end = artwork.convert(artwork.bounds, to: sheet)
        let size = end.width + (start.width - end.width) * t
        cover.frame = .init(
            x: panel.minX + end.minX + (start.minX - source.minX - end.minX) * t,
            y: y + end.minY + (start.minY - source.minY - end.minY) * t,
            width: size,
            height: size
        )
        cover.layer.cornerRadius = 12 - 4 * t
        if let image = artwork.image ?? thumbnail.image, cover.image !== image { cover.image = image }
    }
    
    func stop() {
        link?.invalidate()
        link = nil
        UIView.performWithoutAnimation { material?.restore() }
        material = nil
        guard isInstalled else { return }
        isInstalled = false
        if let originalResizing {
            content.layer.removeAnimation(forKey: Self.fadeKey)
            content.autoresizingMask = originalResizing
            content.layer.allowsGroupOpacity = originalGroupOpacity
            content.alpha = 1
        }
        if sheet.layer.mask === clip { sheet.layer.mask = nil }
        sheet.backgroundColor = originalBackground
        sheet.alpha = 1
        thumbnail.alpha = 1
        artwork.alpha = 1
        cover.removeFromSuperview()
        portal.removeFromSuperview()
        portal.setValue(nil, forKey: "sourceView")
    }
}

@MainActor
private struct PlayerSheetMaterial {
    private static let background = NSSelectorFromString("_background")
    private static let setBackground = NSSelectorFromString("_setBackground:")
    
    private weak var presentation: UISheetPresentationController?
    let controls: UIView
    private let container: UIView
    private let containerAlpha: CGFloat
    private let glass: NSObject
    private let large: Any?
    private let nonLarge: Any?
    private let radius: CGFloat
    
    init?(_ presentation: UISheetPresentationController, container: UIView, thumbnail: UIImageView) {
        guard let controls = container.subviews.first(where: { thumbnail.isDescendant(of: $0) }),
              controls.responds(to: Self.background), controls.responds(to: Self.setBackground),
              let glassType = NSClassFromString("_UIViewGlass"),
              let glass = controls.perform(Self.background)?.takeUnretainedValue() as? NSObject,
              glass.isKind(of: glassType),
              ["_largeBackground", "_nonLargeBackground", "_cornerRadiusForPresentationAndDismissal",
               "_setLargeBackground:", "_setNonLargeBackground:", "_setCornerRadiusForPresentationAndDismissal:"]
                .allSatisfy({ presentation.responds(to: NSSelectorFromString($0)) }),
              let radius = presentation.value(forKey: "_cornerRadiusForPresentationAndDismissal") as? CGFloat else { return nil }
        self.presentation = presentation
        self.container = container
        containerAlpha = container.alpha
        self.controls = controls
        self.glass = glass
        self.radius = radius
        large = presentation.value(forKey: "_largeBackground")
        nonLarge = presentation.value(forKey: "_nonLargeBackground")
        // The portal must mirror only the controls. The sheet owns the glass until UIKit finishes or cancels.
        container.alpha = 0
        controls.perform(Self.setBackground, with: nil)
        apply(large: glass, nonLarge: nil, radius: container.bounds.height / 2)
    }
    
    func restore() {
        apply(large: large, nonLarge: nonLarge, radius: radius)
        controls.perform(Self.setBackground, with: glass)
        container.alpha = containerAlpha
    }
    
    private func apply(large: Any?, nonLarge: Any?, radius: CGFloat) {
        presentation?.perform(NSSelectorFromString("_setLargeBackground:"), with: large)
        presentation?.perform(NSSelectorFromString("_setNonLargeBackground:"), with: nonLarge)
        presentation?.setValue(radius, forKey: "cornerRadiusForPresentationAndDismissal")
    }
}
