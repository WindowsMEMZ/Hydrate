//
//  FileTrackContentView.swift
//  Hydrate
//
//  Created by memz233 on 6/23/26.
//

import OSLog
import SwiftUI
import SafariServices

struct FileTrackContentView: View {
    var track: TrackStructure
    var work: Work
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        let url = DownloadManager.shared.contentURL(track: track, of: work)
            ?? track.mediaStreamUrl.flatMap { URL(string: $0) }
        Group {
            switch track.type {
            case .text:
                TextTrackContentView(url: url)
            case .image:
                ImageTrackContentView(url: url)
            case .other:
                OtherTrackContentView(url: url)
            default: EmptyView()
            }
        }
        .navigationTitle(track.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("关闭", systemImage: "xmark") {
                    dismiss()
                }
            }
        }
    }
}

private struct TextTrackContentView: View {
    var url: URL?
    @State private var content: String?
    @State private var isFailedToLoadContent = false
    var body: some View {
        if let url, !isFailedToLoadContent {
            if let content {
                ScrollView {
                    Text(verbatim: content)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding()
                }
            } else {
                ProgressView()
                    .controlSize(.large)
                    .onAppear {
                        Task {
                            await loadContent(url)
                        }
                    }
            }
        } else {
            TrackContentErrorView()
        }
    }
    
    private func loadContent(_ url: URL) async {
        guard let (data, _) = try? await URLSession.shared.data(from: url) else {
            isFailedToLoadContent = true
            return
        }
        
        let respStr: String
        if let str = String(data: data, encoding: .utf8) {
            respStr = str
        } else if let str = String(
            data: data,
            encoding: .init(rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
            ))
        ) {
            respStr = str
        } else if let str = String(data: data, encoding: .utf16) {
            respStr = str
        } else {
            os_log(.fault, """
            Failed to decode string from content of URL: \(url.absoluteString)
            """)
            isFailedToLoadContent = true
            return
        }
        
        content = respStr
    }
}

private struct ImageTrackContentView: View {
    var url: URL?
    @State private var platformImage: UIImage?
    var body: some View {
        if let url {
            RemoteImage(url: url, showsProgress: true) { image in
                platformImage = image
            }
            .scaledToFit()
            .toolbar {
                if let platformImage {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("存储到相册", systemImage: "square.and.arrow.down") {
                            UIImageWriteToSavedPhotosAlbum(platformImage, nil, nil, nil)
                            Toast.done.show(String(localized: "已存储"))
                        }
                    }
                }
            }
        } else {
            TrackContentErrorView()
        }
    }
}

private struct OtherTrackContentView: View {
    var url: URL?
    var body: some View {
        if let url {
            GenericUIViewControllerRepresentable(viewController: {
                let controller = SFSafariViewController(url: url)
                return controller
            }())
            .ignoresSafeArea()
            .toolbarVisibility(.hidden, for: .navigationBar)
        } else {
            TrackContentErrorView()
        }
    }
}

private struct TrackContentErrorView: View {
    var body: some View {
        ContentUnavailableView("载入内容时出错", systemImage: "xmark.octagon.fill")
    }
}
