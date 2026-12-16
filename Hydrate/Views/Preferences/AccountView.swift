//
//  AccountView.swift
//  Hydrate
//
//  Created by Mark Chan on 2025/5/1.
//

import SwiftUI
import Translation

struct AccountView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("AccountToken") private var accountToken = ""
    @AppStorage("CachedUserName") private var cachedUserName = ""
    @AppStorage("RecentWorkPreservingCount") private var recentWorkPreservingCount = 10
    @AppStorage("AutoTranscribeEnabled") private var autoTranscribeEnabled = false
    @AppStorage("TranscriptionTranslationEnabled") private var transcriptionTranslationEnabled = false
    @AppStorage("TranscriptionTranslationTarget") private var transcriptionTranslationTarget = ""
    @AppStorage("PlaybackBackgroundRespondsToAudio") private var respondsToAudio = true
    @AppStorage("BlurContentInAppSwitcher") private var blurContentInAppSwitcher = false
    @AppStorage("DownloadSubtitleWithAudio") private var downloadSubtitleWithAudio = true
    var body: some View {
        NavigationStack {
            List {
                if !accountToken.isEmpty {
                    Section {
                        HStack {
                            UsernameAvatarView()
                                .frame(width: 60, height: 60)
                            Text(cachedUserName)
                        }
                        Button("退出登录", role: .destructive) {
                            accountToken = ""
                            cachedUserName = ""
                        }
                    }
                } else {
                    NavigationLink(destination: { AuthenticationView(isRegistration: false) }, label: {
                        Label("登录", systemImage: "key.fill")
                    })
                    NavigationLink(destination: { AuthenticationView(isRegistration: true) }, label: {
                        Label("注册", systemImage: "person.badge.plus")
                    })
                }
                Section {
                    Toggle("播放页背景随音乐律动", isOn: $respondsToAudio)
                    Toggle("在 App 切换器中模糊内容", isOn: $blurContentInAppSwitcher)
                } header: {
                    Text("通用")
                }
                Section {
                    Picker("保留最近浏览", selection: $recentWorkPreservingCount) {
                        Text("10 条").tag(10)
                        Text("20 条").tag(20)
                        Text("50 条").tag(50)
                        Text("100 条").tag(100)
                    }
                } header: {
                    Text("资料库")
                }
                Section {
                    Toggle("转写未提供字幕文件的音声", isOn: $autoTranscribeEnabled)
                        .onChange(of: autoTranscribeEnabled) {
                            if autoTranscribeEnabled {
                                Task {
                                    try? await LyricsTranscriber.ensureAssets()
                                }
                            }
                        }
                    Toggle(isOn: $transcriptionTranslationEnabled) {
                        Text("自动翻译字幕内容")
                            .background {
                                if transcriptionTranslationEnabled {
                                    Color.clear
                                        .translationTask(source: .init(identifier: "ja"), target: LyricTranslation._language(fromTarget: transcriptionTranslationTarget)) { session in
                                            Task {
                                                try? await session.translate("こんにちは")
                                            }
                                        }
                                }
                            }
                    }
                    if transcriptionTranslationEnabled {
                        Picker("翻译目标语言", selection: $transcriptionTranslationTarget) {
                            Text("自动").tag("")
                            Text("English").tag("en")
                            Text("简体中文").tag("zh-Hans")
                        }
                    }
                } header: {
                    Text("字幕")
                }
                Section {
                    Toggle("下载音频时自动下载字幕文件", isOn: $downloadSubtitleWithAudio)
                    NavigationLink("音频类型偏好") {
                        AudioTypePreferencesView()
                            .navigationBarTitleDisplayMode(.inline)
                    }
                    NavigationLink(destination: { StorageManagementView() }) {
                        HStack {
                            Text("管理存储空间")
                            Spacer()
                            Text(ByteCountFormatter().string(fromByteCount: DownloadManager.shared.contentTotalSize()))
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("下载")
                }
                Section {
                    NavigationLink(destination: { AboutView() }, label: {
                        Label("关于 App", systemImage: "info.circle.fill")
                    })
                }
            }
            .navigationTitle("账户")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭", systemImage: "xmark") {
                        dismiss()
                    }
                }
            }
        }
    }
    
    private struct AuthenticationView: View {
        let isRegistration: Bool
        
        @Environment(\.dismiss) private var dismiss
        @AppStorage("AccountToken") private var accountToken = ""
        @AppStorage("CachedUserName") private var cachedUserName = ""
        @State private var username = ""
        @State private var password = ""
        @State private var confirmation = ""
        @State private var isSubmitting = false
        
        private var title: String {
            isRegistration ? String(localized: "注册") : String(localized: "登录")
        }
        
        var body: some View {
            Form {
                Section {
                    TextField("用户名", text: $username)
                        .autocorrectionDisabled()
                    SecureField("密码", text: $password)
                    if isRegistration {
                        SecureField("确认密码", text: $confirmation)
                    }
                }
                Section {
                    Button(action: submit) {
                        if isSubmitting {
                            ProgressView().frame(maxWidth: .infinity)
                        } else {
                            Text(title)
                        }
                    }
                    .disabled(isSubmitting || username.isEmpty || password.isEmpty || (isRegistration && password != confirmation))
                }
            }
            .navigationTitle(title)
            .interactiveDismissDisabled(!username.isEmpty || !password.isEmpty || !confirmation.isEmpty)
        }
        
        private func submit() {
            isSubmitting = true
            var parameters = ["name": username, "password": password]
            if isRegistration {
                parameters["recommenderUuid"] = UUID().uuidString
            }
            let endpoint = isRegistration ? "reg" : "me"
            Networking.authenticate("https://api.asmr.one/api/auth/\(endpoint)", parameters: parameters) { response in
                isSubmitting = false
                if let token = response?.token, let name = response?.user?.name {
                    accountToken = token
                    cachedUserName = name
                    dismiss()
                } else {
                    Toast.error.show(response?.error ?? String(localized: "未知错误"))
                }
            }
        }
    }
}
