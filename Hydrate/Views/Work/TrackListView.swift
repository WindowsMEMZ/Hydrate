//
//  TrackListView.swift
//  Hydrate
//
//  Created by memz233 on 6/23/26.
//

import SwiftUI

private let folderAnimation = Animation.spring(response: 0.25, dampingFraction: 1)

struct TrackListView<TrailingArena: View>: View {
    var tracks: [TrackStructure]
    var work: Work
    var trailingArena: (TrackStructure) -> TrailingArena
    @State private var trackListHeight: CGFloat = 1
    @State private var presentingFileTrack: TrackStructure?
    var body: some View {
        List {
            ForEach(tracks.enumerated(), id: \.element.id) { index, track in
                ContentsOfTrack(
                    track: track,
                    tracks: tracks,
                    work: work,
                    presentingFileTrack: $presentingFileTrack,
                    onHeightChange: index == 0 ? updateHeight : nil,
                    trailingArena: trailingArena
                )
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .scrollDisabled(true)
        .scrollContentBackground(.hidden)
        .frame(height: tracks.isEmpty ? 1 : trackListHeight)
        .padding(.horizontal, -16)
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            geometry.contentSize.height
        } action: { _, height in
            updateHeight(height)
        }
        .sheet(item: $presentingFileTrack) { track in
            NavigationStack {
                FileTrackContentView(track: track, work: work)
            }
        }
    }
    
    private func updateHeight(_ height: CGFloat) {
        let height = max(1, height)
        guard trackListHeight != height else { return }
        withAnimation(trackListHeight == 1 ? nil : folderAnimation) {
            trackListHeight = height
        }
    }
}

private struct ContentsOfTrack<TrailingArena: View>: View {
    var track: TrackStructure
    var tracks: [TrackStructure]
    var work: Work
    @Binding var presentingFileTrack: TrackStructure?
    var indentWidth: CGFloat = 0
    var onHeightChange: ((CGFloat) -> Void)?
    var trailingArena: (TrackStructure) -> TrailingArena
    @State private var isFolderExpanded = false
    
    private var isFolder: Bool {
        track.type == .folder && track.children != nil
    }
    
    var body: some View {
        Button {
            if isFolder {
                withAnimation(folderAnimation) {
                    isFolderExpanded.toggle()
                }
            } else if track.type == .audio {
                AudioPlayer.shared.startPlayback(of: track, in: tracks, of: work)
            } else {
                presentingFileTrack = track
            }
        } label: {
            HStack(alignment: .top) {
                Spacer(minLength: 0)
                    .frame(width: indentWidth)
                Image(systemName: isFolder ? "folder" : symbol)
                    .frame(width: 30)
                    .foregroundStyle(.accent)
                Text(track.title)
                Spacer()
                if isFolder {
                    Image(systemName: "chevron.forward.circle.fill")
                        .font(.system(size: 13))
                        .rotationEffect(.degrees(isFolderExpanded ? 90 : 0))
                } else {
                    trailingArena(track)
                }
            }
            .foregroundStyle(Color.primary)
            .background {
                if let onHeightChange {
                    ListHeightReader(onHeightChange: onHeightChange)
                }
            }
        }
        if isFolderExpanded, let children = track.children {
            ForEach(children) { child in
                ContentsOfTrack(
                    track: child,
                    tracks: tracks,
                    work: work,
                    presentingFileTrack: $presentingFileTrack,
                    indentWidth: indentWidth + 15,
                    trailingArena: trailingArena
                )
            }
        }
    }
    
    private var symbol: String {
        switch track.type {
        case .audio: "music.quarternote.3"
        case .text: "text.document"
        case .image: "photo"
        default: "document"
        }
    }
}

// SwiftUI reports the final scroll geometry only after the list's row animation finishes.
private struct ListHeightReader: UIViewRepresentable {
    let onHeightChange: (CGFloat) -> Void
    
    func makeUIView(context: Context) -> Observer {
        let observer = Observer()
        observer.isUserInteractionEnabled = false
        return observer
    }
    
    func updateUIView(_ observer: Observer, context: Context) {
        observer.onHeightChange = onHeightChange
    }
    
    final class Observer: UIView {
        var onHeightChange: ((CGFloat) -> Void)?
        private weak var observedList: UICollectionView?
        private var observation: NSKeyValueObservation?
        
        override func didMoveToWindow() {
            super.didMoveToWindow()
            observedList = nil
            observation = nil
            guard window != nil, let superview else { return }
            let ancestors = sequence(first: superview, next: { $0.superview })
            guard let list = ancestors.lazy.compactMap({ $0 as? UICollectionView }).first else { return }
            observedList = list
            observation = list.observe(\.contentSize, options: [.initial, .new]) { [weak self] list, _ in
                DispatchQueue.main.async { [weak self, weak list] in
                    guard let self, let list, list === observedList else { return }
                    onHeightChange?(list.contentSize.height)
                }
            }
        }
    }
}
