import Foundation

var failures = 0
func check(_ label: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
    if ok { print("ok   \(label)") } else { failures += 1; print("FAIL \(label) \(detail())") }
}

/// A frame as the page script would report it.
func frame(
    media: Bool = true, audible: Bool = false, video: Bool = false, watching: Bool = false, area: Double = 0, pip: Bool = false
) -> FrameMedia {
    FrameMedia(report: [
        "id": "f", "top": true, "media": media, "audible": audible, "video": video, "watching": watching,
        "area": area, "pip": pip,
    ])
}
func tab(_ frames: FrameMedia...) -> TabMedia { MediaRules.summary(of: frames) }
func leaves(_ media: TabMedia, enabled: Bool = true, stillShown: Bool = false) -> Bool {
    MediaRules.entersPictureInPicture(leaving: media, isEnabled: enabled, isStillShown: stillShown)
}

// Reading a report.
do {
    let read = FrameMedia(report: ["media": true, "audible": true, "video": true, "watching": true, "area": 172_800, "pip": true])
    check("1 report reads every field", read == FrameMedia(
        hasMedia: true, isAudible: true, hasVideo: true, isWatching: true, videoArea: 172_800, inPictureInPicture: true
    ), "\(read)")
    check("2 an empty report is a quiet frame", FrameMedia(report: [:]) == FrameMedia())
    let odd = FrameMedia(report: ["media": "yes", "audible": 1, "area": -40, "pip": NSNull()])
    check("3 wrong types read as off", odd.hasMedia == false && odd.inPictureInPicture == false && odd.videoArea == 0, "\(odd)")
    check("4 an area that isn't finite reads as none", FrameMedia(report: ["area": Double.infinity]).videoArea == 0)
}

// A tab is its frames together.
do {
    check("5 no frames, no media", MediaRules.summary(of: [FrameMedia]()) == TabMedia())
    let page = frame(media: false)
    let player = frame(audible: true, video: true, watching: true, area: 100)
    check("6 sound in a frame is sound in the tab", tab(page, player).isAudible)
    check("7 a quiet page with a paused video", tab(frame(video: true)) == TabMedia(hasMedia: true, hasVideo: true))
    check("8 one frame out is the tab out", tab(page, frame(video: true, pip: true)).inPictureInPicture)
}

// The speaker mark.
do {
    let playing = tab(frame(audible: true))
    let paused = tab(frame())
    let none = tab(frame(media: false))
    check("9 playing shows the speaker", MediaRules.mark(playing, isMuted: false) == .playing)
    check("10 paused shows nothing", MediaRules.mark(paused, isMuted: false) == .none)
    check("11 muted and playing shows the muted mark", MediaRules.mark(playing, isMuted: true) == .muted)
    check("12 muted and paused keeps the muted mark", MediaRules.mark(paused, isMuted: true) == .muted)
    check("13 muted with no media shows nothing", MediaRules.mark(none, isMuted: true) == .none)
    check("14 a muted autoplaying video is not sound", MediaRules.mark(tab(frame(video: true)), isMuted: false) == .none)
}

// Leaving a tab.
do {
    let watching = tab(frame(audible: true, video: true, watching: true, area: 100))
    check("15 a playing video goes along", leaves(watching))
    check("16 not when the setting is off", !leaves(watching, enabled: false))
    check("17 not while the tab is still on screen, as in a Pair", !leaves(watching, stillShown: true))
    check("18 a paused video stays", !leaves(tab(frame(video: true))))
    check("19 audio alone stays", !leaves(tab(frame(audible: true))))
    check("20 a silent or page-muted video stays", !leaves(tab(frame(video: true, watching: false))))
    check("21 a video already out is left alone", !leaves(tab(frame(audible: true, video: true, watching: true, pip: true))))
    // Sound from one frame and a silent video in another is not a video being watched.
    check("22 music in one frame, a silent clip in another", !leaves(tab(frame(audible: true), frame(video: true))))
    check("23 a watched video in a frame goes along", leaves(tab(frame(media: false), frame(audible: true, video: true, watching: true))))
}

// Which frame the command acts on.
do {
    func pick(_ frames: [(id: String, media: FrameMedia)]) -> String? { MediaRules.pictureFrame(in: frames) }
    check("24 no video, no frame", pick([("a", frame()), ("b", frame(audible: true))]) == nil)
    check("25 the only video", pick([("a", frame()), ("b", frame(video: true, area: 10))]) == "b")
    check("26 the larger of two paused videos", pick([("a", frame(video: true, area: 10)), ("b", frame(video: true, area: 90))]) == "b")
    check("27 a watched video beats a larger paused one",
          pick([("a", frame(video: true, watching: true, area: 10)), ("b", frame(video: true, area: 90))]) == "a")
    check("28 the one already out beats them all, so the command brings it back",
          pick([("a", frame(video: true, watching: true, area: 90)), ("b", frame(video: true, area: 10, pip: true))]) == "b")
    check("29 a frame out with no video left still answers", pick([("a", frame(pip: true))]) == "a")
}

// Idle tabs.
do {
    check("30 a playing tab keeps its page", MediaRules.keepsPage(tab(frame(audible: true))))
    check("31 a tab whose video is out keeps its page", MediaRules.keepsPage(tab(frame(video: true, pip: true))))
    check("32 a paused tab can unload", !MediaRules.keepsPage(tab(frame(video: true))))
}

print(failures == 0 ? "All media checks passed." : "\(failures) media check(s) failed.")
exit(failures == 0 ? 0 : 1)
