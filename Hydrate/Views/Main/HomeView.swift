//
//  HomeView.swift
//  Hydrate
//
//  Created by Mark Chan on 2025/4/30.
//

import SwiftUI
import SDWebImageSwiftUI

struct HomeView: View {
    @Namespace var allWorkNavigationNamespace
    @AppStorage("AccountToken") var accountToken = ""
    @State var userSuggestionWorks = [Work]()
    @State var popularWorks = [Work]()
    @State var allWorks = [Work]()
    @State var currentPage = 1
    @State var totalPage = 0
    @State var isLoadingMore = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 25) {
                if !accountToken.isEmpty {
                    VStack(alignment: .leading) {
                        Text("专属精选推荐")
                            .font(.system(size: 22, weight: .bold))
                        WorkListView(works: userSuggestionWorks)
                    }
                }
                VStack(alignment: .leading) {
                    Text("热门")
                        .font(.system(size: 22, weight: .bold))
                    WorkListView(works: popularWorks)
                }
                VStack(alignment: .leading) {
                    Text("所有作品")
                        .font(.system(size: 22, weight: .bold))
                    WorkListView(works: allWorks)
                        .workListStyle(.grid)
                        .onLastItemAppear {
                            if !isLoadingMore && currentPage <= totalPage {
                                loadMore()
                            }
                        }
                    if isLoadingMore {
                        HStack {
                            Spacer()
                            ProgressView()
                                .controlSize(.large)
                            Spacer()
                        }
                    }
                }
            }
            .padding()
        }
        .navigationTitle("主页")
        .refreshable {
            refresh()
        }
        .onAppear {
            refresh()
        }
    }
    
    func refresh() {
        if !accountToken.isEmpty {
            Networking.requestJSON(
                "https://api.asmr.one/api/recommender/recommend-for-user",
                method: .post,
                parameters: [
                    "keyword": " ",
                    "page": 1,
                    "subtitle": 0,
                    "localSubtitledWorks": [Int](),
                    "withPlaylistStatus": [Int]()
                ],
                headers: globalRequestHeaders
            ) { respJson, isSuccess in
                if isSuccess {
                    userSuggestionWorks = (try? JSONDecoder().decode(
                        [Work].self,
                        from: try! respJson["works"].rawData()
                    )) ?? []
                }
            }
        }
        Networking.requestJSON(
            "https://api.asmr.one/api/recommender/popular",
            method: .post,
            parameters: [
                "keyword": " ",
                "page": 1,
                "subtitle": 0,
                "localSubtitledWorks": [Int](),
                "withPlaylistStatus": [Int]()
            ]
        ) { respJson, isSuccess in
            if isSuccess {
                popularWorks = (try? JSONDecoder().decode(
                    [Work].self,
                    from: try! respJson["works"].rawData()
                )) ?? []
            }
        }
        currentPage = 1
        totalPage = 0
        Networking.requestJSON("https://api.asmr.one/api/works?order=create_date&sort=desc&page=1&subtitle=0") { respJson, isSuccess in
            if isSuccess {
                allWorks = (try? JSONDecoder().decode(
                    [Work].self,
                    from: try! respJson["works"].rawData()
                )) ?? []
                totalPage = (respJson["pagination"]["totalCount"].int ?? 1) / (respJson["pagination"]["pageSize"].int ?? 1) + 1
                currentPage += 1
            }
        }
    }
    func loadMore() {
        isLoadingMore = true
        Networking.requestJSON("https://api.asmr.one/api/works?order=create_date&sort=desc&page=\(currentPage)&subtitle=0") { respJson, isSuccess in
            if isSuccess {
                allWorks += (try? JSONDecoder().decode(
                    [Work].self,
                    from: try! respJson["works"].rawData()
                )) ?? []
                totalPage = (respJson["pagination"]["totalCount"].int ?? 1) / (respJson["pagination"]["pageSize"].int ?? 1) + 1
                currentPage += 1
            }
            isLoadingMore = false
        }
    }
}
