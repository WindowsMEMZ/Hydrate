//
//  AudioPlayer.swift
//  Hydrate
//
//  Created by memz233 on 6/10/26.
//

import OSLog
import Speech
import Combine
import SwiftUI
import Network
import Foundation
import NowPlaying
import AVFoundation
import GroupActivities

@Observable
final class AudioPlayer: MediaSessionRepresentable {
    static let shared = AudioPlayer()
    
    let id: String = UUID().uuidString
    
    let _player: AVQueuePlayer = .init()
    private(set) var audioTap: PlaybackAudioTap?
    var media: NowPlayingInfo? {
        didSet {
            guard media?.playURL != oldValue?.playURL
                    || media?.currentTrack != oldValue?.currentTrack
                    || media?.sourceWork.id != oldValue?.sourceWork.id else {
                media?.makePersistent()
                return
            }
            if queue.currentItem != media?.currentTrack
                || media?.sourceWork.id != oldValue?.sourceWork.id {
                resetQueueFromMedia()
            }
            mediaDidUpdate()
        }
    }
    
    private var _observers: [AnyCancellable] = []
    private let _networkPathMonitor = NWPathMonitor()
    private var isNetworkConstrained = false
    
    var repeatMode: MediaCommand.RepeatMode {
        didSet {
            repeatModeDidUpdate()
        }
    }
    var isShuffleEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isShuffleEnabled, forKey: "PlayerShuffleEnabled")
            queue.setShuffleEnabled(isShuffleEnabled)
        }
    }
    
    init() {
        self.media = .persistent
        
        self.repeatMode = .init(
            rawValue: UserDefaults.standard.integer(forKey: "PlayerRepeatMode")
        ) ?? .off
        self.isShuffleEnabled = UserDefaults.standard.bool(forKey: "PlayerShuffleEnabled")
        resetQueueFromMedia()
        mediaDidUpdate()
        
        _player.publisher(for: \.timeControlStatus).sink { [weak self] status in
            self?.timeControlStatusDidUpdate(status)
        }.store(in: &_observers)
        NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification).sink { [weak self] notification in
            self?.playerItemDidReachEnd(notification.object as? AVPlayerItem)
        }.store(in: &_observers)
        
        _networkPathMonitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            isNetworkConstrained = path.isConstrained
        }
        _networkPathMonitor.start(queue: .init(
            label: "com.memz233.Hydrate.AudioPlayer.network-monitor",
            qos: .background
        ))
    }
    
    deinit {
        _networkPathMonitor.cancel()
    }
    
    var audioDuration: TimeInterval?
    var _playbackState = MediaPlaybackSnapshot.PlaybackState.stopped {
        didSet { _playbackStateUpdateDate = .now }
    }
    private var _playbackStateUpdateDate = Date.now
    private var lyricSeek: (id: UUID, time: TimeInterval)?
    var elapsedTime: TimeInterval = 0
    private var mediaSession: MediaSession<AudioPlayer>?
    private var queue = PlaybackQueue<TrackStructure>()
    private var lyricsLoadingTask: Task<Void, Never>?
    
    @ObservationIgnored
    @AppStorage("AutoTranscribeEnabled") private var autoTranscribeEnabled = false
    @ObservationIgnored
    @AppStorage("TranscriptionTranslationEnabled") private var transcriptionTranslationEnabled = false
    private var transcribingTask: Task<Void, Never>?
    private var transcriptionTranslationTasks: [Int: Task<Void, Never>] = [:]
    var transcriptions: [Transcription]?
    
    private var groupSessionSubscriptions: [AnyCancellable] = []
    private var groupSessionSinkActivitiesTask: Task<Void, Never>?
    private var groupSession: GroupSession<NowPlayingInfo>? {
        didSet {
            if let session = groupSession {
                _player.playbackCoordinator.coordinateWithSession(session)
            } else {
                pause()
            }
        }
    }
    
    var content: (any MediaContentRepresentable)? {
        guard let media else { return nil }
        return MusicContent(
            id: String(media.sourceWork.id) + media.playFileName,
            songTitle: media.playFileName,
            artistName: media.sourceWork.artistNames,
            albumName: media.sourceWork.title,
            type: .audio,
            duration: audioDuration != nil ? .finite(audioDuration!) : nil,
            artwork: Artwork(id: String(media.sourceWork.id)) { _ in
                guard let url = URL(string: media.sourceWork.mainCoverUrl) else { throw URLError(.badURL) }
                let data = try await ArtworkLoader.data(for: url)
                return try ArtworkRepresentation(data: data)
            }
        )
    }
    var playbackSnapshot: MediaPlaybackSnapshot? {
        MediaPlaybackSnapshot(
            state: _playbackState,
            elapsedTime: elapsedTime,
            timestamp: _playbackStateUpdateDate
        )
    }
    var commands: [MediaCommand] {[
        .play { self.play() },
        .pause { self.pause() },
        .next { self.playNext() },
        .previous { self.playPrevious() },
        .seekToPosition { [unowned self] time in
            await _player.seek(to: CMTime(seconds: time, preferredTimescale: 60000))
        },
        .seekForward(beginAction: {}) { [unowned self] in
            await _player.seek(
                to: CMTime(seconds: _player.currentTime().seconds + 15, preferredTimescale: 60000),
                toleranceBefore: .zero,
                toleranceAfter: .zero
            )
        },
        .seekBackward(beginAction: {}) { [unowned self] in
            await _player.seek(
                to: CMTime(seconds: _player.currentTime().seconds - 15, preferredTimescale: 60000),
                toleranceBefore: .zero,
                toleranceAfter: .zero
            )
        },
        .changeRepeatMode(
            current: repeatMode,
            supported: [.off, .all, .one]
        ) { [unowned self] mode in
            repeatMode = mode
        },
        .changeShuffleMode(
            current: isShuffleEnabled ? .items : .off,
            supported: [.off, .items]
        ) { [unowned self] mode in
            isShuffleEnabled = mode == .items
        }
    ]}
    
    var isPlaying: Bool {
        if case .playing(_) = _playbackState {
            true
        } else {
            false
        }
    }
    var isStarred: Bool {
        get {
            if let media {
                return media.sourceWork.userRating != nil
            } else {
                return false
            }
        }
        set {
            media?.sourceWork.userRating = newValue ? 5 : nil
        }
    }
    var pendingLyricTime: TimeInterval? { lyricSeek?.time }
    var currentTime: TimeInterval {
        _player.currentTime().seconds
    }
    var upcomingTracks: [TrackStructure] {
        queue.upcomingItems
    }
    
    func startPlayback(
        of track: TrackStructure,
        in tracks: [TrackStructure],
        of work: Work
    ) {
        let audioTracks = playableTracks(in: tracks, sharingFolderWith: track, of: work)
        guard let index = audioTracks.firstIndex(of: track) else { return }
        queue.reset(with: Array(audioTracks[index...]), shuffled: isShuffleEnabled)
        playQueuedTrack(track, in: tracks, of: work)
    }
    
    func playUpcomingTrack(at offset: Int) {
        guard let media,
              queue.selectUpcoming(at: offset),
              let track = queue.currentItem else { return }
        playQueuedTrack(track, in: media.sourceTracks, of: media.sourceWork)
    }
    
    func playNext() {
        guard let media,
              queue.advance(repeating: repeatMode == .all),
              let track = queue.currentItem else { return }
        playQueuedTrack(track, in: media.sourceTracks, of: media.sourceWork)
    }
    
    func playPrevious() {
        guard let media else { return }
        guard currentTime < 3, queue.retreat(), let track = queue.currentItem else {
            seek(to: 0)
            return
        }
        playQueuedTrack(track, in: media.sourceTracks, of: media.sourceWork)
    }
    
    func cycleRepeatMode() {
        switch repeatMode {
        case .off: repeatMode = .all
        case .all: repeatMode = .one
        default: repeatMode = .off
        }
    }
    
    func play() {
        _activateMediaSessionIfNeeded()
        if lyricSeek == nil, let duration = audioDuration, currentTime >= duration {
            seek(to: 0)
        }
        _playbackState = .buffering
        _player.play()
    }
    func pause() {
        _player.pause()
    }
    func seekPrecisely(to time: TimeInterval, startPlayback: Bool = false) {
        guard let item = _player.currentItem, time.isFinite else { return }
        let id = UUID()
        lyricSeek = (id, time)
        elapsedTime = time
        _player.seek(
            to: CMTime(seconds: time, preferredTimescale: 60000),
            toleranceBefore: .zero,
            toleranceAfter: .zero
        ) { [weak self, weak item] finished in
            Task { @MainActor in
                guard let self, self.lyricSeek?.id == id else { return }
                self.lyricSeek = nil
                guard let item, self._player.currentItem === item else { return }
                self.elapsedTime = finished ? time : self.currentTime
            }
        }
        if startPlayback { play() }
    }
    
    func seek(to time: TimeInterval) {
        lyricSeek = nil
        _player.seek(to: CMTime(seconds: time, preferredTimescale: 60000))
        elapsedTime = time
    }
    
    func _activateMediaSessionIfNeeded() {
        guard mediaSession == nil else { return }
        
        Task {
            self.mediaSession = MediaSession(self)
            try? await self.mediaSession?.requestToBecomeApplicationPrimary()
            try? await self.mediaSession?.requestToBecomeSystemPrimary()
        }
    }
    func _deactivateMediaSession() {
        self.mediaSession = nil
    }
    
    private func mediaDidUpdate() {
        lyricSeek = nil
        lyricsLoadingTask?.cancel()
        let previousTranscribingTask = transcribingTask
        previousTranscribingTask?.cancel()
        transcribingTask = Task {
            await previousTranscribingTask?.value
        }
        transcriptionTranslationTasks.values.forEach { $0.cancel() }
        transcriptionTranslationTasks.removeAll()
        transcriptions = nil
        groupSessionSinkActivitiesTask?.cancel()
        groupSessionSubscriptions.removeAll()
        groupSession = nil
        
        guard let media else {
            audioTap = nil
            _player.removeAllItems()
            audioDuration = nil
            elapsedTime = 0
            return
        }
        
        let mediaURL = URL(string: media.playURL)!
        var _urlAssetOptions: [String: Any]?
        if media.playURL.hasSuffix(".data") {
            _urlAssetOptions = [
                AVURLAssetOverrideMIMETypeKey: "audio/mpeg"
            ]
        }
        let asset = AVURLAsset(url: mediaURL, options: _urlAssetOptions)
        let newItem = AVPlayerItem(asset: asset)
        let tap = PlaybackAudioTap(item: newItem)
        audioTap = tap
        _player.replaceCurrentItem(with: newItem)
        elapsedTime = 0
        repeatModeDidUpdate()
        if !media.preventAutoPlaying {
            Task {
                _ = try? await AVAudioSession.sharedInstance().activate()
                guard self._player.currentItem === newItem else { return }
                self.play()
            }
        }
        
        audioDuration = nil
        Task {
            let duration = try? await newItem.asset.load(.duration).seconds
            guard _player.currentItem === newItem else { return }
            audioDuration = duration?.isFinite == true ? duration : nil
        }
        if media.lyrics == nil {
            lyricsLoadingTask = Task {
                let lyrics = await parseLyrics(
                    for: media.currentTrack,
                    in: media.sourceTracks,
                    of: media.sourceWork
                )
                guard !Task.isCancelled, _player.currentItem === newItem else { return }
                self.media?.lyrics = lyrics
                if lyrics != nil {
                    transcribingTask?.cancel()
                    transcriptionTranslationTasks.values.forEach { $0.cancel() }
                    transcriptions = nil
                }
            }
        }
        
        if media.lyrics == nil && autoTranscribeEnabled {
            let cleanupTask = transcribingTask
            transcribingTask = Task { [weak self] in
                await cleanupTask?.value
                guard !Task.isCancelled, let self else { return }
                
                transcriptions = []
                let transcriber = await LyricsTranscriber(audioTap: tap)
                let constrained = isNetworkConstrained
                do {
                    if !isNetworkConstrained {
                        try await transcriber.transcribeStream(mediaURL) { [weak self] result in
                            DispatchQueue.main.async {
                                self?._updateTranscription(from: result, constrained: constrained)
                            }
                        }
                    } else {
                        try await transcriber.transcribe { [weak self] result in
                            DispatchQueue.main.async {
                                self?._updateTranscription(from: result, constrained: constrained)
                            }
                        }
                    }
                } catch {
                    os_log(.fault, "Transcriber was interrupted with error: \(error)")
                }
            }
        }
        
        groupSessionSinkActivitiesTask = Task { [weak self] in
            if case .activationPreferred = await media.prepareForActivation(),
               (try? await media.activate()) == true {
                for await session in type(of: media).sessions() {
                    guard !Task.isCancelled, let self else { return }
                    
                    self.groupSession = session
                    
                    self.groupSessionSubscriptions.removeAll()
                    session.$state.sink { state in
                        if case .invalidated = state {
                            self.groupSession = nil
                            self.groupSessionSubscriptions.removeAll()
                        }
                    }.store(in: &self.groupSessionSubscriptions)
                    
                    session.join()
                    
                    session.$activity.sink { activity in
                        self.media = activity
                    }.store(in: &self.groupSessionSubscriptions)
                }
            }
        }
        
        media.makePersistent()
    }
    private func timeControlStatusDidUpdate(_ status: AVPlayer.TimeControlStatus) {
        switch status {
        case .paused:
            _playbackState = .paused
        case .waitingToPlayAtSpecifiedRate:
            _playbackState = .buffering
        case .playing:
            _playbackState = .playing(rate: _player.rate)
        @unknown default: break
        }
        elapsedTime = pendingLyricTime ?? currentTime
    }
    private func repeatModeDidUpdate() {
        UserDefaults.standard.set(
            repeatMode.rawValue,
            forKey: "PlayerRepeatMode"
        )
        
        // Keep the completed item available while the app advances its logical queue.
        _player.actionAtItemEnd = .pause
    }
    private func playerItemDidReachEnd(_ item: AVPlayerItem?) {
        guard item === _player.currentItem else { return }
        
        if repeatMode == .one {
            seek(to: 0)
            _player.play()
        } else {
            playNext()
        }
    }
    
    private func playableTracks(
        in tracks: [TrackStructure],
        sharingFolderWith track: TrackStructure,
        of work: Work
    ) -> [TrackStructure] {
        (tracks.folderContents(containing: track) ?? []).filter {
            $0.type == .audio
                && (DownloadManager.shared.contentURL(track: $0, of: work) != nil
                    || URL(string: $0.mediaStreamUrl ?? "")?.scheme != nil)
        }
    }
    
    private func resetQueueFromMedia() {
        guard let media else {
            queue.reset(with: [], shuffled: isShuffleEnabled)
            return
        }
        let tracks = playableTracks(
            in: media.sourceTracks,
            sharingFolderWith: media.currentTrack,
            of: media.sourceWork
        )
        let remaining = tracks.firstIndex(of: media.currentTrack).map { Array(tracks[$0...]) }
            ?? [media.currentTrack]
        queue.reset(with: remaining, shuffled: isShuffleEnabled)
    }
    
    private func playQueuedTrack(
        _ track: TrackStructure,
        in tracks: [TrackStructure],
        of work: Work
    ) {
        guard let url = DownloadManager.shared.contentURL(track: track, of: work)
                ?? URL(string: track.mediaStreamUrl ?? ""), url.scheme != nil else { return }
        if media?.currentTrack == track,
           media?.sourceWork.id == work.id,
           media?.playURL == url.absoluteString {
            seek(to: 0)
            play()
            return
        }
        media = .init(
            sourceWork: work,
            sourceTracks: tracks,
            currentTrack: track,
            playURL: url.absoluteString,
            playFileName: (track.title as NSString).deletingPathExtension,
            lyrics: nil
        )
    }
    
    private func _updateTranscription(
        from result: SpeechTranscriber.Result,
        constrained: Bool
    ) {
        let resultID = result.range.start.value.hashValue
        var timeRange: ClosedRange<Double>?
        if !constrained {
            timeRange = result.range.start.seconds...result.range.end.seconds
        }
        if var last = transcriptions?.last,
           last.id == resultID || result.isFinal {
            last.attributedString = result.text
            last.isFinal = result.isFinal
            last._timeRange = timeRange
            // modification requires exclusive access
            if let count = transcriptions?.count {
                transcriptions?[count - 1] = last
                if result.isFinal {
                    _translateTranscription(last)
                }
            }
        } else {
            let transcription = Transcription(
                id: resultID,
                attributedString: result.text,
                isFinal: result.isFinal,
                _timeRange: timeRange
            )
            transcriptions?.append(transcription)
            if result.isFinal {
                _translateTranscription(transcription)
            }
        }
    }
    private func _translateTranscription(_ transcription: Transcription) {
        guard transcriptionTranslationEnabled,
              transcriptionTranslationTasks[transcription.id] == nil,
              let mediaURL = media?.playURL else { return }
        
        let sourceText = transcription.string
        transcriptionTranslationTasks[transcription.id] = Task { [weak self] in
            let translation = await LyricTranslation.shared.translate(sourceText)
            guard !Task.isCancelled,
                  let self,
                  media?.playURL == mediaURL,
                  let translation,
                  let index = transcriptions?.firstIndex(where: {
                      $0.id == transcription.id && $0.string == sourceText
                  }) else { return }
            
            transcriptions?[index].translation = translation
        }
    }
    
    struct Transcription: Identifiable, Hashable {
        let id: Int
        var attributedString: AttributedString
        var isFinal: Bool
        var translation: String?
        
        var _timeRange: ClosedRange<Double>?
        
        var string: String {
            String(attributedString.characters)
        }
    }
}

extension Array<AudioPlayer.Transcription> {
    func asLyrics() -> [ClosedRange<Double>: String]? {
        if contains(where: { $0._timeRange != nil }) {
            return reduce(into: [:]) { partialResult, transcription in
                if let range = transcription._timeRange {
                    partialResult.updateValue(
                        transcription.string,
                        forKey: range
                    )
                }
            }
        } else {
            return nil
        }
    }
    
    func asLyricTranslations() -> [ClosedRange<Double>: String] {
        reduce(into: [:]) { partialResult, transcription in
            if let range = transcription._timeRange,
               let translation = transcription.translation {
                partialResult.updateValue(translation, forKey: range)
            }
        }
    }
}

extension MediaCommand.RepeatMode: @retroactive RawRepresentable {
    public init?(rawValue: Int) {
        switch rawValue {
        case 0: self = .off
        case 1: self = .one
        case 2: self = .all
        default: return nil
        }
    }
    
    public var rawValue: Int {
        switch self {
        case .off: 0
        case .one: 1
        case .all: 2
        @unknown default: -1
        }
    }
}
