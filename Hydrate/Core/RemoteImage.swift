//
//  RemoteImage.swift
//  Hydrate
//
//  Created by Closure on 12/17/26.
//

import SwiftUI

enum ArtworkLoader {
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.requestCachePolicy = .returnCacheDataElseLoad
        configuration.urlCache = URLCache(
            memoryCapacity: 32 * 1024 * 1024,
            diskCapacity: 256 * 1024 * 1024,
            directory: URL.cachesDirectory.appending(path: "Artwork")
        )
        return URLSession(configuration: configuration)
    }()
    
    static func request(for url: URL) -> URLRequest {
        .init(url: url, cachePolicy: .returnCacheDataElseLoad)
    }
    
    static func data(for url: URL) async throws -> Data {
        if url.isFileURL {
            return try Data(contentsOf: url, options: .mappedIfSafe)
        }
        let (data, response) = try await session.data(for: request(for: url))
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return data
    }
    
    static func image(for url: URL) async throws -> UIImage {
        let data = try await data(for: url)
        try Task.checkCancellation()
        guard let image = UIImage(data: data) else { throw URLError(.cannotDecodeContentData) }
        return await image.byPreparingForDisplay() ?? image
    }
}

struct RemoteImage: View {
    private static let recentImages: NSCache<NSURL, CachedImage> = {
        let cache = NSCache<NSURL, CachedImage>()
        cache.countLimit = 24
        return cache
    }()
    
    let url: URL?
    var placeholder: Color = .gray
    var showsProgress = false
    var onLoad: ((UIImage) -> Void)?
    
    var body: some View {
        if let url {
            if onLoad == nil, let cached = Self.recentImages.object(forKey: url as NSURL) {
                cached.image.resizable()
            } else if url.isFileURL || onLoad != nil {
                OriginalImage(url: url, placeholder: placeholder, showsProgress: showsProgress, onLoad: onLoad)
                    .id(url)
            } else {
                AsyncImage(request: ArtworkLoader.request(for: url)) { phase in
                    if let image = phase.image {
                        image.resizable()
                            .onAppear {
                                Self.recentImages.setObject(CachedImage(image), forKey: url as NSURL)
                            }
                    } else {
                        placeholder
                    }
                }
                .asyncImageURLSession(ArtworkLoader.session)
                .id(url)
            }
        } else {
            placeholder
        }
    }
    
    private final class CachedImage {
        let image: Image
        
        init(_ image: Image) {
            self.image = image
        }
    }
    
    private struct OriginalImage: View {
        let url: URL
        let placeholder: Color
        let showsProgress: Bool
        let onLoad: ((UIImage) -> Void)?
        @State private var image: UIImage?
        
        var body: some View {
            Group {
                if let image {
                    Image(uiImage: image).resizable()
                } else if showsProgress {
                    ProgressView().controlSize(.large)
                } else {
                    placeholder
                }
            }
            .task {
                guard image == nil, let loaded = try? await ArtworkLoader.image(for: url),
                      !Task.isCancelled else { return }
                image = loaded
                if let onLoad {
                    onLoad(loaded)
                } else {
                    recentImages.setObject(CachedImage(Image(uiImage: loaded)), forKey: url as NSURL)
                }
            }
        }
    }
}
