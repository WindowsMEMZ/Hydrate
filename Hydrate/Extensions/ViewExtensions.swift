//
//  ViewExtensions.swift
//  Hydrate
//
//  Created by memz233 on 6/22/26.
//

import SwiftUI

extension Color {
    init(hex: Int, alpha: Double = 1) {
        let components = (
            R: Double((hex >> 16) & 0xff) / 255,
            G: Double((hex >> 08) & 0xff) / 255,
            B: Double((hex >> 00) & 0xff) / 255
        )
        self.init(
            .sRGB,
            red: components.R,
            green: components.G,
            blue: components.B,
            opacity: alpha
        )
    }
}

extension View {
    @ViewBuilder
    func wrapIf(
        _ condition: Bool,
        @ViewBuilder in container: (Self) -> some View
    ) -> some View {
        if condition {
            container(self)
        } else {
            self
        }
    }
    
    @ViewBuilder
    func wrapIf(
        _ condition: Bool,
        @ViewBuilder in container: (Self) -> some View,
        @ViewBuilder else elseContainer: (Self) -> some View
    ) -> some View {
        if condition {
            container(self)
        } else {
            elseContainer(self)
        }
    }
}

extension View {
    func inversedMask<Mask: View>(
        @ViewBuilder content: () -> Mask
    ) -> some View {
        mask {
            Rectangle()
                .overlay {
                    content()
                        .blendMode(.destinationOut)
                }
        }
    }
}

extension View {
    func onInitialAppear(perform action: (() -> Void)? = nil) -> some View {
        modifier(_InitialAppearModifier(perform: action))
    }
}
struct _InitialAppearModifier: ViewModifier {
    var action: (() -> Void)?
    
    init(perform action: (() -> Void)? = nil) {
        self.action = action
    }
    
    @State private var hasAppeared = false
    
    func body(content: Content) -> some View {
        content.onAppear {
            if !hasAppeared {
                action?()
                hasAppeared = true
            }
        }
    }
}

extension View {
    func _variadic<V: View>(@ViewBuilder process: @escaping (_VariadicView.Children) -> V) -> some View {
        modifier(VariadicModifier(process: process))
    }
}
private struct VariadicModifier<V: View>: ViewModifier {
    var process: (_VariadicView.Children) -> V
    func body(content: Content) -> some View {
        _VariadicView.Tree(Root(process: process)) {
            content
        }
    }
    
    private struct Root<Result: View>: _VariadicView_MultiViewRoot {
        var process: (_VariadicView.Children) -> Result
        func body(children: _VariadicView.Children) -> some View {
            process(children)
        }
    }
}

extension View {
    func insert<V: View>(@ViewBuilder content: @escaping () -> V) -> some View {
        self._variadic { children in
            if let c = children.first {
                c
                ForEach(children.dropFirst(1)) { child in
                    content()
                    child
                }
            }
        }
    }
}
