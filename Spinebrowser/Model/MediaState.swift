import Foundation

/// What one frame's document says about its media. The page script sends one whenever it changes.
struct FrameMedia: Equatable {
    /// The frame has an audio or video element with something to play.
    var hasMedia = false
    /// Something is playing with sound the page means to be heard. Tab mute doesn't change it.
    var isAudible = false
    /// A video with a picture that Picture in Picture can take.
    var hasVideo = false
    /// That video is playing with its sound on.
    var isWatching = false
    /// How much of the window that video covers, in points squared. Picks between frames.
    var videoArea: Double = 0
    /// A video in this frame is in Picture in Picture.
    var inPictureInPicture = false
}

extension FrameMedia {
    /// Reads a report from the page script. Anything missing or of the wrong type reads as off.
    init(report: [String: Any]) {
        func flag(_ key: String) -> Bool { report[key] as? Bool ?? false }
        hasMedia = flag("media")
        isAudible = flag("audible")
        hasVideo = flag("video")
        isWatching = flag("watching")
        let area = (report["area"] as? NSNumber)?.doubleValue ?? 0
        videoArea = area.isFinite ? max(0, area) : 0
        inPictureInPicture = flag("pip")
    }
}

/// A tab's media: every frame of its page taken together.
struct TabMedia: Equatable {
    var hasMedia = false
    var isAudible = false
    var hasVideo = false
    var isWatching = false
    var inPictureInPicture = false
}

/// The mark a tab wears for its sound.
enum SoundMark: Equatable {
    case none, playing, muted
}

enum MediaRules {
    static func summary(of frames: some Sequence<FrameMedia>) -> TabMedia {
        var tab = TabMedia()
        for frame in frames {
            tab.hasMedia = tab.hasMedia || frame.hasMedia
            tab.isAudible = tab.isAudible || frame.isAudible
            tab.hasVideo = tab.hasVideo || frame.hasVideo
            tab.isWatching = tab.isWatching || frame.isWatching
            tab.inPictureInPicture = tab.inPictureInPicture || frame.inPictureInPicture
        }
        return tab
    }

    /// A muted tab wears its mark for as long as its page has media, playing or not.
    /// Otherwise the speaker shows only while something can be heard.
    static func mark(_ media: TabMedia, isMuted: Bool) -> SoundMark {
        if isMuted { return media.hasMedia ? .muted : .none }
        return media.isAudible ? .playing : .none
    }

    /// Leaving a tab sends its video to Picture in Picture only when someone was watching it:
    /// playing, with a picture and with its sound on. A paused video, a page with only audio and
    /// a silent clip looping in a page all stay put, and so does a tab still on screen as the
    /// other side of a Pair or in another window.
    static func entersPictureInPicture(leaving media: TabMedia, isEnabled: Bool, isStillShown: Bool) -> Bool {
        isEnabled && !isStillShown && media.hasVideo && media.isWatching && !media.inPictureInPicture
    }

    /// The frame whose video the Picture in Picture command acts on: the one already in Picture
    /// in Picture, so the command brings it back; else one being watched; else the largest video.
    static func pictureFrame<ID>(in frames: [(id: ID, media: FrameMedia)]) -> ID? {
        func rank(_ media: FrameMedia) -> Int {
            (media.inPictureInPicture ? 2 : 0) + (media.isWatching ? 1 : 0)
        }
        var best: (id: ID, media: FrameMedia)?
        for frame in frames where frame.media.hasVideo || frame.media.inPictureInPicture {
            guard let current = best else {
                best = frame
                continue
            }
            let ahead = (rank(frame.media), frame.media.videoArea) > (rank(current.media), current.media.videoArea)
            if ahead { best = frame }
        }
        return best?.id
    }

    /// An idle tab that is playing, or whose video is out in Picture in Picture, keeps its page.
    static func keepsPage(_ media: TabMedia) -> Bool {
        media.isAudible || media.inPictureInPicture
    }
}
