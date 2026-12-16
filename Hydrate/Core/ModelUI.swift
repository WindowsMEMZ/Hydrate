//
//  ModelUI.swift
//  Hydrate
//
//  Created by memz233 on 6/22/26.
//

import SwiftUI

struct _WorkPreviewView: View {
    var work: Work
    var body: some View {
        VStack(alignment: .leading) {
            RemoteImage(url: URL(string: work.mainCoverUrl))
                .scaledToFill()
                .frame(width: windowBounds.width - 100, height: windowBounds.width - 100)
                .clipped()
                .cornerRadius(8)
                .padding(.horizontal)
                .padding(.vertical, 5)
            Group {
                Text(work.title)
                    .font(.system(size: 16, weight: .semibold))
                Text(work.artistNames)
                    .foregroundStyle(.gray)
                Spacer()
                    .frame(height: 3)
                Text(work.tags.map(\.name).joined(separator: " · "))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.gray)
            }
            .padding(.horizontal)
        }
        .frame(width: windowBounds.width - 70, height: windowBounds.width + 40)
    }
    
    @diagnose(DeprecatedDeclaration, as: ignored)
    private var windowBounds: CGRect {
        UIApplication.shared.connectedScenes.activeWindowScene?.keyWindow?.bounds
        ?? UIScreen.main.bounds
    }
}

struct _WorkContextActions: View {
    var work: Work
    @AppStorage("AccountToken") private var accountToken = ""
    @AppStorage("AudioTypePreferencesHaveReviewed") private var preferencesHaveReviewed = false
    var body: some View {
        Section {
            if !accountToken.isEmpty {
                if work.userRating != nil {
                    Button("从收藏中移除", systemImage: "trash", role: .destructive) {
                        Networking.setFavorite(false, for: work.id) { isSuccess in
                            if isSuccess {
                                LibraryCache.shared.removeFavorite(work)
                            } else {
                                Toast.error.show(String(localized: "移除时出错"))
                            }
                            
                        }
                    }
                } else {
                    Button("收藏", systemImage: "star") {
                        Networking.setFavorite(true, for: work.id) { isSuccess in
                            if isSuccess {
                                LibraryCache.shared.addFavorite(work)
                                Toast.done.show(String(localized: "已添加到收藏"))
                            } else {
                                Toast.error.show(String(localized: "收藏时出错"))
                            }
                        }
                    }
                }
            }
            if !DownloadManager.shared.isDownloaded(workID: work.id) {
                Button("下载全部音频", systemImage: "arrow.down.circle") {
                    if !preferencesHaveReviewed,
                       let scene = UIApplication.shared.connectedScenes.activeWindowScene,
                       let window = scene.keyWindow {
                        let controller = UIHostingController(rootView: NavigationStack {
                            EnvironmentReader(\.dismiss) { dismiss in
                                AudioTypePreferencesView()
                                    .toolbar {
                                        ToolbarItem(placement: .topBarTrailing) {
                                            Button("确认", systemImage: "checkmark") {
                                                dismiss()
                                                preferencesHaveReviewed = true
                                                downloadAll()
                                            }
                                            .buttonStyle(.glassProminent)
                                        }
                                    }
                            }
                        }.interactiveDismissDisabled())
                        window.rootViewController?.present(controller, animated: true)
                    } else {
                        downloadAll()
                    }
                }
            } else {
                Button("移除全部音频", systemImage: "xmark.circle", role: .destructive) {
                    DownloadManager.shared.removeAllTracks(of: work)
                }
            }
        }
        Section {
            Link(destination: URL(string: "https://www.asmr.one/work/\(work.source_id)")!) {
                Label("在浏览器中打开", systemImage: "safari")
            }
            if let media = AudioPlayer.shared.media, media.sourceWork == work {
                ShareLink("分享作品...", item: media, preview: media.sharePreview)
            } else {
                ShareLink("分享作品...", item: URL(string: "https://www.asmr.one/work/\(work.source_id)")!)
            }
        }
    }
    
    private func downloadAll() {
        Networking.requestData(
            "https://api.asmr.one/api/tracks/\(work.id)?v=1",
            headers: globalRequestHeaders
        ) { respData, isSuccess in
            if isSuccess,
               let tracks = try? JSONDecoder().decode(
                [TrackStructure].self,
                from: respData
               ) {
                DownloadManager.shared.downloadAll(tracks, of: work)
            }
        }
    }
}
