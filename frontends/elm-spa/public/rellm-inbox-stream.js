// The browser half of `Shared.InboxStreams`: one long-lived gRPC-Web server stream per signed-in account
// (`Rellm.StreamInbox`), because `elm-grpc` can't do server streaming. Elm hands over the URL, the access token and
// the encoded `StreamInboxRequest` (base64); this file does the `fetch`, cuts the response into gRPC-Web frames
// and passes each message's bytes (base64) back. It knows nothing about what is in them.
//
//   Elm -> JS   openInboxStream  { key, generation, url, token, request }   (replaces any stream with that key)
//               closeInboxStream key                                         ("" closes every stream)
//   JS -> Elm   inboxStreamEvent { key, generation, type: "open" }
//                                { key, generation, type: "frame", data }    (one protobuf message, base64)
//                                { key, generation, type: "end", status, reason }
//   JS -> Elm   pageVisibilityChanged  true | false                          (so hidden tabs can drop their streams;
//                                                                              the native app's inactive tabs count as hidden)
//
// `status` on "end" is the gRPC status code (0 = the server ended the stream cleanly), or null when there is none
// (a network failure, or an HTTP error that never reached gRPC; `reason` says which).
//
// gRPC-Web framing: every frame is 1 flag byte (0x00 data, 0x80 trailers) + a 4-byte big-endian length + payload.
// The trailers payload is HTTP-header text ("grpc-status: 0\r\n...").
(function () {
  'use strict';

  function bytesToBase64(bytes) {
    var chunks = [];
    for (var i = 0; i < bytes.length; i += 0x8000) {
      chunks.push(String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000)));
    }
    return btoa(chunks.join(''));
  }

  function base64ToBytes(text) {
    var binary = atob(text);
    var bytes = new Uint8Array(binary.length);
    for (var i = 0; i < binary.length; i++) {
      bytes[i] = binary.charCodeAt(i);
    }
    return bytes;
  }

  // The request message wrapped as one gRPC-Web data frame.
  function frameRequest(message) {
    var framed = new Uint8Array(5 + message.length);
    framed[0] = 0;
    new DataView(framed.buffer).setUint32(1, message.length, false);
    framed.set(message, 5);
    return framed;
  }

  function parseTrailers(bytes) {
    var text = new TextDecoder().decode(bytes);
    var result = {};
    text.split(/\r?\n/).forEach(function (line) {
      var colon = line.indexOf(':');
      if (colon > 0) {
        result[line.slice(0, colon).trim().toLowerCase()] = line.slice(colon + 1).trim();
      }
    });
    return result;
  }

  function statusOf(headers) {
    var raw = headers['grpc-status'];
    return raw === undefined || raw === '' ? null : parseInt(raw, 10);
  }

  // The server sends a frame at least every 25 seconds (a heartbeat when nothing changed). A connection that stays open but
  // delivers nothing for this long is dead -- a proxy or NAT that dropped it silently -- and is reconnected, resuming.
  var IDLE_MS = 75000;

  window.attachRellmInboxStreams = function (app) {
    var streams = {};

    function send(key, generation, payload) {
      payload.key = key;
      payload.generation = generation;
      app.ports.inboxStreamEvent.send(payload);
    }

    function close(key) {
      var stream = streams[key];
      if (stream) {
        delete streams[key];
        clearTimeout(stream.idle);
        stream.controller.abort();
      }
    }

    function open(args) {
      close(args.key);
      var controller = new AbortController();
      var stream = { controller: controller, generation: args.generation };
      streams[args.key] = stream;
      var finished = false;

      // (Re)starts the idle deadline: called when the request goes out and whenever bytes arrive.
      function touch() {
        clearTimeout(stream.idle);
        stream.idle = setTimeout(function () {
          finish(null, 'idle');
          controller.abort();
        }, IDLE_MS);
      }

      // Only the stream that is still current may report: an aborted one's late "end" must not look like the
      // new stream failing.
      function finish(status, reason) {
        if (finished || streams[args.key] !== stream) {
          return;
        }
        finished = true;
        clearTimeout(stream.idle);
        delete streams[args.key];
        send(args.key, args.generation, { type: 'end', status: status, reason: reason });
      }

      touch();
      fetch(args.url.replace(/\/+$/, '') + '/rellm.Rellm/StreamInbox', {
        method: 'POST',
        headers: {
          'content-type': 'application/grpc-web+proto',
          accept: 'application/grpc-web+proto',
          'x-grpc-web': '1',
          authorization: args.token
        },
        body: frameRequest(base64ToBytes(args.request)),
        signal: controller.signal,
        cache: 'no-store'
      })
        .then(function (response) {
          if (!response.ok) {
            // 404/405/501 and friends: a server that predates `StreamInbox` (or isn't a Rellm server at all).
            finish(null, 'http-' + response.status);
            return;
          }
          // A refusal can come back as a "trailers-only" response: the gRPC status in the headers, no body.
          var headerStatus = statusOf({ 'grpc-status': response.headers.get('grpc-status') || '' });
          if (headerStatus !== null && headerStatus !== 0) {
            finish(headerStatus, 'grpc');
            return;
          }
          if (streams[args.key] === stream) {
            send(args.key, args.generation, { type: 'open' });
          }
          return read(response.body.getReader());
        })
        .catch(function (error) {
          if (error && error.name === 'AbortError') {
            return;
          }
          finish(null, 'network');
        });

      function read(reader) {
        var buffer = new Uint8Array(0);

        function pump() {
          return reader.read().then(function (chunk) {
            if (chunk.done) {
              finish(null, 'closed');
              return;
            }
            touch();
            var joined = new Uint8Array(buffer.length + chunk.value.length);
            joined.set(buffer, 0);
            joined.set(chunk.value, buffer.length);
            buffer = joined;

            while (buffer.length >= 5) {
              var length = new DataView(buffer.buffer, buffer.byteOffset, buffer.byteLength).getUint32(1, false);
              if (buffer.length < 5 + length) {
                break;
              }
              var flag = buffer[0];
              var payload = buffer.slice(5, 5 + length);
              buffer = buffer.slice(5 + length);
              if (flag & 0x80) {
                finish(statusOf(parseTrailers(payload)), 'grpc');
                return;
              }
              if (streams[args.key] === stream) {
                send(args.key, args.generation, { type: 'frame', data: bytesToBase64(payload) });
              }
            }
            return pump();
          });
        }

        return pump();
      }
    }

    app.ports.openInboxStream.subscribe(open);

    app.ports.closeInboxStream.subscribe(function (key) {
      if (key === '') {
        Object.keys(streams).forEach(close);
      } else {
        close(key);
      }
    });

    // Elm needs to know when the tab is hidden for a while (to stop holding a connection per account open for
    // nobody) and when it comes back.
    //
    // The native iOS/macOS app (frontends/ios) keeps every tab's page loaded side by side, so a page can be "hidden"
    // without the document knowing: it says so through `window.rellmNative.inactive` and a `rellm-native-active`
    // event. (Preloaded tabs must not each hold their own connection -- a user may have only a few.)
    function visible() {
      return document.visibilityState !== 'hidden' && !(window.rellmNative && window.rellmNative.inactive);
    }
    var lastVisible = true; // what Elm assumes at startup
    function sendVisibility() {
      var now = visible();
      if (now === lastVisible) { return; }
      lastVisible = now;
      app.ports.pageVisibilityChanged.send(now);
    }
    document.addEventListener('visibilitychange', sendVisibility);
    document.addEventListener('rellm-native-active', sendVisibility);
    sendVisibility(); // a page that starts out hidden (a preloaded tab)
  };
})();
