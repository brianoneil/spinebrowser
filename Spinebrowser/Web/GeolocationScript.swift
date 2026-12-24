/// Answers a page's location requests on the Mac, where WebKit has no location source of its own
/// and no public way for an app to give it one. iOS pages use WebKit's.
///
/// Every request still goes to WebKit first. WebKit refuses insecure pages and frames that
/// weren't given `allow="geolocation"`, and otherwise asks the app's UI delegate, so those rules
/// stay WebKit's. This only supplies the position afterwards. The script runs in the page's own
/// world and proves nothing: `WebGeolocation` answers it only for an origin the delegate allowed.
enum GeolocationScript {
    static let handlerName = "spineLocation"

    static let source = """
    (function () {
      'use strict';
      var handler = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.\(handlerName);
      if (!handler || typeof Geolocation === 'undefined') return;
      var proto = Geolocation.prototype;
      var nativeGet = proto.getCurrentPosition, nativeWatch = proto.watchPosition, nativeClear = proto.clearWatch;
      var live = new Map();

      function make(type, values) {
        var made = Object.create(type ? type.prototype : Object.prototype);
        Object.keys(values).forEach(function (name) {
          Object.defineProperty(made, name, { value: values[name], enumerable: true });
        });
        Object.defineProperty(made, 'toJSON', { value: function () { return Object.assign({}, values); } });
        return made;
      }
      function position(fix) {
        return make(window.GeolocationPosition, {
          coords: make(window.GeolocationCoordinates, {
            latitude: fix.latitude, longitude: fix.longitude, accuracy: fix.accuracy,
            altitude: fix.altitude, altitudeAccuracy: fix.altitudeAccuracy, heading: fix.heading, speed: fix.speed
          }),
          timestamp: fix.timestamp
        });
      }
      function failure(code, message) {
        return make(window.GeolocationPositionError, { code: code, message: message });
      }

      function begin(geolocation, success, error, options, once) {
        var request = { done: false, timer: 0 };
        var limit = options && options.timeout !== undefined ? Math.max(0, Number(options.timeout) || 0) : Infinity;
        // "No wait, a recent one will do": leave time to fetch the position the app already has.
        if (options && options.maximumAge > 0) limit = Math.max(limit, 1000);
        var high = !!(options && options.enableHighAccuracy);
        var id;
        function end() {
          if (request.done) return;
          request.done = true;
          clearTimeout(request.timer);
          live.delete(id);
          nativeClear.call(geolocation, id);
        }
        function fail(code, message, keep) {
          if (request.done) return;
          if (!keep) end();
          if (typeof error === 'function') error(failure(code, message));
        }
        request.end = end;
        // WebKit applies its rules and asks the person. Its refusal is final.
        id = nativeWatch.call(geolocation, function () {}, function (refusal) {
          if (refusal.code === 1) fail(1, refusal.message);
        });
        live.set(id, request);

        // Each question is held until there's an answer, or comes back empty to be asked again,
        // so a page that has gone stops asking and the location source stops with it.
        function ask(question, then) {
          if (request.done) return;
          handler.postMessage(question).then(function (answer) {
            if (request.done) return;
            if (!answer) return ask(question, then);
            if (answer.error) return fail(answer.error, 'Location is not available');
            then(answer);
          }, function () { fail(2, 'Location is not available'); });
        }
        function next(after) {
          ask({ kind: 'next', after: after, high: high }, function (fix) {
            clearTimeout(request.timer);
            if (once) end();
            // The page's own exception must not stop its watch.
            setTimeout(function () { if (once || !request.done) success(position(fix)); }, 0);
            if (!once) next(fix.sequence);
          });
        }
        ask({ kind: 'ready' }, function () {
          // The page's timeout doesn't count the time a person takes to answer.
          if (limit < 2147483648) {
            request.timer = setTimeout(function () { fail(3, 'Timed out finding the location', !once); }, limit);
          }
          next(0);
        });
        return id;
      }

      function replace(name, body) {
        var own = Object.getOwnPropertyDescriptor(proto, name);
        Object.defineProperty(proto, name, Object.assign({}, own, { value: body }));
      }
      // Anything malformed goes to WebKit, which throws what the page expects.
      function wellFormed(target, success, error) {
        return target instanceof Geolocation && typeof success === 'function' && (error == null || typeof error === 'function');
      }
      replace('getCurrentPosition', function getCurrentPosition(success, error, options) {
        if (!wellFormed(this, success, error)) return nativeGet.apply(this, arguments);
        begin(this, success, error, options, true);
      });
      replace('watchPosition', function watchPosition(success, error, options) {
        if (!wellFormed(this, success, error)) return nativeWatch.apply(this, arguments);
        return begin(this, success, error, options, false);
      });
      replace('clearWatch', function clearWatch(id) {
        var request = live.get(id);
        if (request) request.end(); else nativeClear.apply(this, arguments);
      });
    })();
    """
}
