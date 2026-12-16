//
//  WorkListView.swift
//  Hydrate
//
//  Created by Mark Chan on 2025/5/3.
//

import SwiftUI

struct WorkListView: View {
    var works: [Work]
    private var style: WorkListViewStyle = .horizontalScroll
    private var onLastItemAppear: (() -> Void)?
    @Namespace private var navigationNamespace
    @Environment(SceneDelegate.self) private var sceneDelegate
    
    init(works: [Work]) {
        self.works = works
    }
    
    var body: some View {
        switch style {
        case .horizontalScroll:
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    cards(size: 150, placeholderCount: 6)
                }
                .scrollTargetLayout()
                .scrollTransition { content, _ in
                    content.offset(x: 14)
                }
                .padding(.trailing, 28)
            }
            .scrollIndicators(.never)
            .scrollTargetBehavior(.viewAligned)
            .padding(.horizontal, -16)
        case .grid:
            HStack {
                Spacer()
                LazyVGrid(columns: [.init(), .init()], spacing: 6) {
                    cards(size: max(0, sceneDelegate.keyWindowBounds.width / 2 - 24), placeholderCount: 10)
                }
                Spacer()
            }
            .padding(.horizontal, -10)
        case .plain:
            ForEach(works) { work in
                NavigationLink { WorkDetailView(id: work.id) } label: {
                    HStack {
                        RemoteImage(url: URL(string: work.mainCoverUrl))
                            .scaledToFill()
                            .frame(width: 60, height: 60)
                            .clipped()
                            .cornerRadius(6)
                        VStack(alignment: .leading) {
                            Text(work.title)
                                .font(.system(size: 13))
                                .lineLimit(1)
                                .foregroundStyle(Color.primary)
                            Text(work.artistNames)
                                .font(.system(size: 12))
                                .lineLimit(1)
                                .foregroundStyle(.gray)
                            Text(work.tags.map(\.name).joined(separator: "·"))
                                .font(.system(size: 12))
                                .lineLimit(1)
                                .foregroundStyle(.gray)
                        }
                    }
                }
                .contextMenu {
                    work.contextActions
                } preview: {
                    work.previewView
                }
                .onAppear {
                    if work.id == works.last?.id {
                        onLastItemAppear?()
                    }
                }
            }
        }
    }
    
    @ViewBuilder
    private func cards(size: CGFloat, placeholderCount: Int) -> some View {
        if works.isEmpty {
            ForEach(0..<placeholderCount, id: \.self) { _ in
                card(for: nil, size: size)
                    .redacted(reason: .placeholder)
            }
        } else {
            ForEach(works) { work in
                NavigationLink {
                    WorkDetailView(id: work.id)
                        .navigationTransition(.zoom(sourceID: work.id, in: navigationNamespace))
                } label: {
                    card(for: work, size: size)
                }
                .contextMenu {
                    work.contextActions
                } preview: {
                    work.previewView
                }
                .onAppear {
                    if work.id == works.last?.id {
                        onLastItemAppear?()
                    }
                }
            }
        }
    }
    
    private func card(for work: Work?, size: CGFloat) -> some View {
        VStack(alignment: .leading) {
            let cover = RemoteImage(url: work.flatMap { URL(string: $0.mainCoverUrl) })
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(.rect(cornerRadius: 7))
                .overlay {
                    if style == .grid {
                        RoundedRectangle(cornerRadius: 7).strokeBorder(Color.gray.opacity(0.6))
                    }
                }
            if let work {
                cover.matchedTransitionSource(id: work.id, in: navigationNamespace)
            } else {
                cover
            }
            Text(work?.title ?? "Title")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.primary)
            Text(work?.artistNames ?? "Placeholder")
                .font(.system(size: 12))
                .foregroundStyle(.gray)
        }
        .lineLimit(1)
        .frame(width: style == .horizontalScroll ? size : nil, alignment: .leading)
        .padding(.horizontal, style == .horizontalScroll ? 5 : 0)
    }
    
    enum WorkListViewStyle {
        case horizontalScroll
        case grid
        case plain
    }
}
extension WorkListView {
    func workListStyle(_ style: WorkListViewStyle) -> Self {
        var mutableCopy = self
        mutableCopy.style = style
        return mutableCopy
    }
    func onLastItemAppear(perform action: (() -> Void)?) -> Self {
        var mutableCopy = self
        mutableCopy.onLastItemAppear = action
        return mutableCopy
    }
}
