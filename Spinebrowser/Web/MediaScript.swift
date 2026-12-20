import Foundation

/// The script every frame of every page runs so the app knows what the page is playing, can
/// silence it and can send its video to Picture in Picture.
///
/// WebKit's public API reports none of this per tab, so the page reports it. The script runs in
/// the page's own world because that is the only place it can see `new Audio()` elements that
/// never join the document: it wraps `play()` to meet them.
///
/// What it can't see: Web Audio (an `AudioContext` makes sound with no media element), and an
/// element outside the document that starts through its `autoplay` attribute alone.
enum MediaScript {
    static let handlerName = "spineMedia"

    /// Calls a command in a frame. `key` is the secret the script was built with, so the page
    /// itself can't unmute a muted tab.
    static func call(_ command: String, _ argument: String = "null", key: String) -> String {
        "window.__spineMedia ? window.__spineMedia('\(key)', '\(command)', \(argument)) : null"
    }

    static func source(key: String) -> String {
        """
        (function () {
          'use strict';
          if (window.__spineMedia) return;
          var handler = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.\(handlerName);
          if (!handler || typeof HTMLMediaElement === 'undefined' || typeof WeakRef === 'undefined') return;
          var proto = HTMLMediaElement.prototype;
          var mutedProperty = Object.getOwnPropertyDescriptor(proto, 'muted');
          if (!mutedProperty || !mutedProperty.get || !mutedProperty.set) return;
          var nativePlay = proto.play;
          var key = '\(key)';
          var id = Math.random().toString(36).slice(2) + Date.now().toString(36);
          var isTop = window.top === window;
          var known = [];
          var seen = new WeakSet();
          // While the tab is muted: what the page itself last asked each element's `muted` to be.
          var wanted = new WeakMap();
          var tabMuted = false;
          var sent = null;
          var started = false;
          var queued = false;
          var recheck = 0;
          var events = ['play', 'playing', 'pause', 'ended', 'emptied', 'volumechange', 'loadstart', 'loadedmetadata',
            'loadeddata', 'webkitpresentationmodechanged', 'enterpictureinpicture', 'leavepictureinpicture'];

          function realMuted(el) { return mutedProperty.get.call(el); }
          function pageMuted(el) { return tabMuted && wanted.has(el) ? wanted.get(el) : realMuted(el); }

          // Silences an element for a muted tab, remembering what the page wanted. An element
          // found unmuted after that was unmuted by its own controls, which bypass the page's
          // `muted`: the wish is recorded and the element silenced again.
          function hold(el) {
            var real = realMuted(el);
            if (!wanted.has(el)) wanted.set(el, real);
            else if (!real) wanted.set(el, false);
            if (!real) mutedProperty.set.call(el, true);
          }

          function isMedia(el) {
            return !!el && (el instanceof HTMLMediaElement || el.tagName === 'VIDEO' || el.tagName === 'AUDIO');
          }

          function track(el) {
            if (!isMedia(el)) return;
            if (!seen.has(el)) {
              seen.add(el);
              known.push(new WeakRef(el));
              // Media events don't bubble, and an element can leave the document while it plays,
              // so each element is listened to directly.
              events.forEach(function (name) { el.addEventListener(name, changed); });
            }
            if (tabMuted) hold(el);
            queue();
          }

          function changed(event) { track(event.target); }

          function queue() {
            if (queued) return;
            queued = true;
            // A microtask, not a timer: timers in a tab that isn't on screen run a second late.
            Promise.resolve().then(function () { queued = false; report(); });
          }

          function elements() {
            var live = [];
            known = known.filter(function (ref) {
              var el = ref.deref();
              if (el) live.push(el);
              return !!el;
            });
            return live;
          }

          function hasSource(el) { return !!(el.currentSrc || el.srcObject) || el.readyState > 0; }
          function playing(el) { return !el.paused && !el.ended && el.readyState >= 1; }
          function loud(el) { return playing(el) && !pageMuted(el) && el.volume > 0; }
          function hasSound(el) {
            if (el.srcObject || el.webkitAudioDecodedByteCount > 0) return true;
            var tracks = el.audioTracks;
            return !(tracks && tracks.length === 0);
          }
          function audible(el) { return loud(el) && hasSound(el); }
          function inPicture(el) {
            return el.webkitPresentationMode === 'picture-in-picture' || document.pictureInPictureElement === el;
          }
          function canPicture(el) {
            if (el.tagName !== 'VIDEO' || !(el.videoWidth > 0 && el.videoHeight > 0) || el.disablePictureInPicture) return false;
            if (typeof el.webkitSupportsPresentationMode === 'function') {
              return el.webkitSupportsPresentationMode('picture-in-picture');
            }
            return !!document.pictureInPictureEnabled;
          }
          function area(el) {
            var box = el.getBoundingClientRect();
            return Math.round(box.width * box.height);
          }

          // The page's main video: the one in Picture in Picture, else one playing, else one
          // playing with sound, else the largest.
          function mainVideo(list) {
            var pick = null;
            var best = -1;
            list.forEach(function (el) {
              var out = inPicture(el);
              if (!out && !canPicture(el)) return;
              var score = (out ? 4e12 : 0) + (playing(el) ? 2e12 : 0) + (audible(el) ? 1e12 : 0) + Math.min(area(el), 9e11);
              if (score > best) { best = score; pick = el; }
            });
            return pick;
          }

          function state() {
            var list = elements();
            var video = mainVideo(list);
            var quiet = false;
            var now = {
              id: id, top: isTop, media: false, audible: false, video: !!video,
              watching: !!video && audible(video), area: video ? area(video) : 0, pip: false
            };
            list.forEach(function (el) {
              if (hasSource(el)) now.media = true;
              if (audible(el)) now.audible = true;
              else if (loud(el)) quiet = true;
              if (inPicture(el)) now.pip = true;
            });
            // An element playing with no audio track may only not have decoded any yet.
            if (quiet && !recheck) recheck = setTimeout(function () { recheck = 0; report(); }, 2000);
            return now;
          }

          function post(message) {
            try {
              handler.postMessage(message).then(function (reply) {
                if (reply && typeof reply.muted === 'boolean') setMuted(reply.muted);
              }, function () {});
            } catch (e) {}
          }

          function report() {
            var now = state();
            var text = JSON.stringify(now);
            if (text === sent) return;
            // A frame with nothing to play never speaks. The page itself always does, once, so
            // the app can forget the page before it.
            if (sent === null && !isTop && !now.media && !now.pip) return;
            sent = text;
            if (!started && isTop) now.fresh = true;
            started = true;
            post(now);
          }

          function setMuted(on) {
            on = !!on;
            if (on === tabMuted) return;
            tabMuted = on;
            elements().forEach(function (el) {
              if (on) {
                hold(el);
              } else if (wanted.has(el)) {
                mutedProperty.set.call(el, wanted.get(el));
                wanted.delete(el);
              }
            });
            queue();
          }

          function picture(on) {
            var el = mainVideo(elements());
            if (!el) return false;
            var out = inPicture(el);
            if (on === null || on === undefined) on = !out;
            if (on === out) return true;
            try {
              if (typeof el.webkitSetPresentationMode === 'function') {
                el.webkitSetPresentationMode(on ? 'picture-in-picture' : 'inline');
              } else if (on) {
                el.requestPictureInPicture();
              } else {
                document.exitPictureInPicture();
              }
            } catch (e) { return false; }
            return true;
          }

          function describe(el) {
            return {
              tag: el.tagName, src: el.currentSrc, connected: el.isConnected, paused: el.paused, ended: el.ended,
              time: el.currentTime, readyState: el.readyState, volume: el.volume,
              muted: realMuted(el), pageMuted: pageMuted(el), audioTracks: el.audioTracks ? el.audioTracks.length : null,
              width: el.videoWidth || 0, height: el.videoHeight || 0, mode: el.webkitPresentationMode || null,
              pip: inPicture(el)
            };
          }

          // A muted tab keeps every element silent, and the page goes on seeing the `muted` it
          // set itself, so its own player doesn't show, save or fight the mute.
          Object.defineProperty(proto, 'muted', {
            configurable: true,
            enumerable: mutedProperty.enumerable,
            get: function () {
              return tabMuted && wanted.has(this) ? wanted.get(this) : mutedProperty.get.call(this);
            },
            set: function (value) {
              if (!tabMuted) { mutedProperty.set.call(this, value); return; }
              // Throws for anything that isn't a media element, as the real setter does.
              mutedProperty.get.call(this);
              track(this);
              wanted.set(this, !!value);
              queue();
            }
          });

          proto.play = function play() {
            try { track(this); } catch (e) {}
            return nativePlay.apply(this, arguments);
          };

          events.forEach(function (name) { document.addEventListener(name, changed, true); });
          addEventListener('pagehide', function () {
            sent = null;
            post({ id: id, top: isTop, gone: true });
          });
          addEventListener('pageshow', function (event) {
            if (event.persisted) { sent = null; report(); }
          });

          Object.defineProperty(window, '__spineMedia', {
            value: function (secret, command, argument) {
              if (secret !== key) return null;
              if (command === 'mute') { setMuted(argument); return tabMuted; }
              if (command === 'picture') return picture(argument);
              if (command === 'state') { report(); return state(); }
              if (command === 'elements') return elements().map(describe);
              return null;
            }
          });

          report();
        })();
        """
    }
}
