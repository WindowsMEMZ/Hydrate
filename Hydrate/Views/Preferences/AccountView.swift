//
//  AccountView.swift
//  Hydrate
//
//  Created by Mark Chan on 2025/5/1.
//

import SwiftUI
import NotifKit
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
                    NavigationLink(destination: { LoginView() }, label: {
                        Label("登录", systemImage: "key.fill")
                    })
                    NavigationLink(destination: { RegisterView() }, label: {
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
    
    struct LoginView: View {
        @Environment(\.dismiss) var dismiss
        @AppStorage("AccountToken") var accountToken = ""
        @AppStorage("CachedUserName") var cachedUserName = ""
        @State var usernameInput = ""
        @State var passwordInput = ""
        @State var isLoggingIn = false
        var body: some View {
            Form {
                Section {
                    TextField("用户名", text: $usernameInput)
                        .autocorrectionDisabled()
                    SecureField("密码", text: $passwordInput)
                }
                Section {
                    Button(action: {
                        isLoggingIn = true
                        Networking.requestJSON(
                            "https://api.asmr.one/api/auth/me",
                            method: .post,
                            parameters: ["name": usernameInput, "password": passwordInput]
                        ) { respJson, isSuccess in
                            if isSuccess, let token = respJson["token"].string, let username = respJson["user"]["name"].string {
                                accountToken = token
                                cachedUserName = username
                                dismiss()
                            } else if let error = respJson["error"].string {
                                NKTipper.automaticStyle.present(text: error, symbol: "xmark.circle.fill")
                            } else {
                                NKTipper.automaticStyle.present(text: "未知错误", symbol: "xmark.circle.fill")
                            }
                            isLoggingIn = false
                        }
                    }, label: {
                        if !isLoggingIn {
                            Text("登录")
                        } else {
                            HStack {
                                Spacer()
                                ProgressView()
                                Spacer()
                            }
                        }
                    })
                    .disabled(usernameInput.isEmpty || passwordInput.isEmpty || isLoggingIn)
                }
            }
            .navigationTitle("登录")
            .interactiveDismissDisabled(!usernameInput.isEmpty || !passwordInput.isEmpty)
        }
    }
    struct RegisterView: View {
        @Environment(\.dismiss) var dismiss
        @AppStorage("AccountToken") var accountToken = ""
        @AppStorage("CachedUserName") var cachedUserName = ""
        @State var usernameInput = ""
        @State var passwordInput = ""
        @State var confirmPasswordInput = ""
        @State var isRegistering = false
        var body: some View {
            Form {
                Section {
                    TextField("用户名", text: $usernameInput)
                        .autocorrectionDisabled()
                    SecureField("密码", text: $passwordInput)
                    SecureField("确认密码", text: $confirmPasswordInput)
                }
                Section {
                    Button(action: {
                        isRegistering = true
                        Networking.requestJSON(
                            "https://api.asmr.one/api/auth/reg",
                            method: .post,
                            parameters: [
                                "name": usernameInput,
                                "password": passwordInput,
                                "recommenderUuid": UUID().uuidString
                            ]
                        ) { respJson, isSuccess in
                            if isSuccess, let token = respJson["token"].string, let username = respJson["user"]["name"].string {
                                accountToken = token
                                cachedUserName = username
                                dismiss()
                            } else if let error = respJson["error"].string {
                                NKTipper.automaticStyle.present(text: error, symbol: "xmark.circle.fill")
                            } else {
                                NKTipper.automaticStyle.present(text: "未知错误", symbol: "xmark.circle.fill")
                            }
                            isRegistering = false
                        }
                    }, label: {
                        if !isRegistering {
                            Text("注册")
                        } else {
                            HStack {
                                Spacer()
                                ProgressView()
                                Spacer()
                            }
                        }
                    })
                    .disabled(usernameInput.isEmpty || passwordInput.isEmpty || passwordInput != confirmPasswordInput || isRegistering)
                }
            }
            .navigationTitle("注册")
            .interactiveDismissDisabled(!usernameInput.isEmpty || !passwordInput.isEmpty || !confirmPasswordInput.isEmpty)
        }
    }
}
