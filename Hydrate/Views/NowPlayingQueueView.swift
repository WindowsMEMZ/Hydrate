//
//  NowPlayingQueueView.swift
//  Hydrate
//
//  Created by Closure on 10/8/26.
//

import SwiftUI
import SDWebImageSwiftUI

struct NowPlayingQueueView: View {
    @State private var audioPlayer = AudioPlayer.shared
    
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(spacing: 10) {
                    modeButton(
                        "随机播放",
                        symbol: "shuffle",
                        isSelected: audioPlayer.isShuffleEnabled,
                        value: audioPlayer.isShuffleEnabled ? String(localized: "已开启") : String(localized: "已关闭")
                    ) {
                        audioPlayer.isShuffleEnabled.toggle()
                    }
                    modeButton(
                        "循环播放",
                        symbol: audioPlayer.repeatMode == .one ? "repeat.1" : "repeat",
                        isSelected: audioPlayer.repeatMode != .off,
                        value: repeatModeDescription
                    ) {
                        audioPlayer.cycleRepeatMode()
                    }
                }
                if let media = audioPlayer.media {
                    VStack(alignment: .leading, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("继续播放")
                                .font(.headline)
                            Text(media.sourceWork.title)
                                .font(.subheadline)
                                .foregroundStyle(.white.opacity(0.6))
                                .lineLimit(1)
                        }
                        if audioPlayer.upcomingTracks.isEmpty {
                            Text("空播放列表")
                                .font(.subheadline)
                                .foregroundStyle(.white.opacity(0.6))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 16)
                        } else {
                            LazyVStack(spacing: 0) {
                                ForEach(Array(audioPlayer.upcomingTracks.enumerated()), id: \.offset) { offset, track in
                                    Button {
                                        audioPlayer.playUpcomingTrack(at: offset)
                                    } label: {
                                        trackRow(track, work: media.sourceWork)
                                            .padding(.vertical, 8)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    Divider()
                                        .overlay(.white.opacity(0.1))
                                        .padding(.leading, 58)
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 30)
            .padding(.top, 30)
            .padding(.bottom, 20)
        }
        .scrollIndicators(.hidden)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    
    private var repeatModeDescription: String {
        switch audioPlayer.repeatMode {
        case .all: String(localized: "列表循环")
        case .one: String(localized: "单曲循环")
        default: String(localized: "已关闭")
        }
    }
    
    private func trackRow(_ track: TrackStructure, work: Work) -> some View {
        HStack(spacing: 14) {
            WebImage(url: URL(string: work.mainCoverUrl)) { image in
                image.resizable()
            } placeholder: {
                Rectangle().fill(.white.opacity(0.15))
            }
            .scaledToFill()
            .frame(width: 44, height: 44)
            .clipShape(.rect(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 4) {
                Text((track.title as NSString).deletingPathExtension)
                    .font(.body)
                    .lineLimit(2)
                Text(work.vas.map(\.name).joined(separator: "/"))
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .accessibilityElement(children: .combine)
    }
    
    private func modeButton(
        _ title: LocalizedStringKey,
        symbol: String,
        isSelected: Bool,
        value: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack {
                Spacer()
                Image(systemName: symbol)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(isSelected ? .black : .white)
                Spacer()
            }
            .padding(.vertical, 10)
            .background(isSelected ? .white.opacity(0.9) : .white.opacity(0.1), in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(value)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
