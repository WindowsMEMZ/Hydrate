//
//  LibraryView.swift
//  Hydrate
//
//  Created by Mark Chan on 2025/5/1.
//

import SwiftUI

struct LibraryView: View {
    @AppStorage("AccountToken") var accountToken = ""
    @State var favoriteWorks = [Work]()
    @State var downloadedWorks = [Work]()
    var body: some View {
        Group {
            if !accountToken.isEmpty {
                Group {
                    if hasContent {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 25) {
                                if !favoriteWorks.isEmpty {
                                    VStack(alignment: .leading) {
                                        NavigationLink(destination: { FavoritesView() }, label: {
                                            HStack(spacing: 5) {
                                                Text("我的收藏")
                                                    .font(.system(size: 22, weight: .bold))
                                                    .foregroundStyle(Color.primary)
                                                Image(systemName: "chevron.forward")
                                                    .font(.system(size: 18, weight: .bold))
                                                    .foregroundStyle(.gray)
                                            }
                                        })
                                        .buttonStyle(.borderless)
                                        WorkListView(works: favoriteWorks)
                                    }
                                }
                                if !downloadedWorks.isEmpty {
                                    VStack(alignment: .leading) {
                                        Text("已下载")
                                            .font(.system(size: 22, weight: .bold))
                                            .foregroundStyle(Color.primary)
                                        WorkListView(works: downloadedWorks)
                                            .workListStyle(.grid)
                                    }
                                }
                            }
                            .padding()
                        }
                    } else {
                        ContentUnavailableView(
                            "无内容",
                            systemImage: "nosign",
                            description: Text("收藏或下载作品以在资料库中显示")
                        )
                    }
                }
                .refreshable {
                    refresh()
                }
                .onAppear {
                    refresh()
                }
            } else {
                ContentUnavailableView(
                    "尚未登录",
                    systemImage: "person.crop.circle.badge.questionmark.fill",
                    description: Text("在“账户”页面登录以访问资料库")
                )
            }
        }
        .navigationTitle("资料库")
    }
    
    private var hasContent: Bool {
        !favoriteWorks.isEmpty || !downloadedWorks.isEmpty
    }
    
    private func refresh() {
        favoriteWorks = LibraryCache.shared.favoriteWorks
        Networking.requestWorks("https://api.asmr.one/api/review?order=updated_at&sort=desc&page=1", headers: globalRequestHeaders) { page in
            if let page {
                favoriteWorks = page.works
                LibraryCache.shared.updateFavorites(favoriteWorks)
            }
        }
        downloadedWorks = DownloadManager.shared.downloadedWorks()
    }
    
    struct FavoritesView: View {
        @AppStorage("AccountToken") var accountToken = ""
        @State var favoriteWorks = [Work]()
        @State var currentPage = 1
        @State var totalPage = 0
        @State var isLoadingMore = false
        var body: some View {
            List {
                WorkListView(works: favoriteWorks)
                    .workListStyle(.plain)
                    .onLastItemAppear {
                        if !isLoadingMore && currentPage <= totalPage {
                            loadMore()
                        }
                    }
                if isLoadingMore {
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                }
                Spacer()
                    .frame(height: 50)
                    .listRowSeparator(.hidden, edges: .bottom)
            }
            .listStyle(.plain)
            .navigationTitle("我的收藏")
            .navigationBarTitleDisplayMode(.inline)
            .refreshable {
                refresh()
            }
            .onAppear {
                refresh()
            }
        }
        
        func refresh() {
            currentPage = 1
            totalPage = 0
            Networking.requestWorks("https://api.asmr.one/api/review?order=updated_at&sort=desc&page=1", headers: globalRequestHeaders) { page in
                if let page {
                    favoriteWorks = page.works
                    totalPage = page.totalPages
                    currentPage += 1
                }
            }
        }
        func loadMore() {
            isLoadingMore = true
            Networking.requestWorks("https://api.asmr.one/api/review?order=updated_at&sort=desc&page=\(currentPage)") { page in
                if let page {
                    favoriteWorks += page.works
                    totalPage = page.totalPages
                    currentPage += 1
                }
                isLoadingMore = false
            }
        }
    }
}
