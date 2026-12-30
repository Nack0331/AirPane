import Foundation

/// iPad Safari 向けの全画面ビューア HTML/CSS/JS を生成する。
/// 外部 CDN やビルドツールに依存せず、単一レスポンスで完結させることでオフライン LAN 環境でも動作する。
enum ViewerHTML {
    static func render(config: AppConfig) -> String {
        """
        <!DOCTYPE html>
        <html lang="ja">
        <head>
          <meta charset="utf-8">
          <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no, viewport-fit=cover">
          <meta name="apple-mobile-web-app-capable" content="yes">
          <meta name="apple-mobile-web-app-status-bar-style" content="black">
          <meta name="apple-mobile-web-app-title" content="AirPane">
          <link rel="apple-touch-icon" href="/apple-touch-icon.png">
          <link rel="manifest" href="/manifest.webmanifest">
          <title>AirPane</title>
          <style>
            * { box-sizing: border-box; -webkit-user-select: none; user-select: none; -webkit-touch-callout: none; }
            html, body {
              margin: 0;
              padding: 0;
              width: 100%;
              height: 100%;
              overflow: hidden;
              background: #000;
              color: #f5f5f7;
              font-family: -apple-system, BlinkMacSystemFont, sans-serif;
            }
            #stage {
              position: fixed;
              inset: 0;
              display: flex;
              align-items: center;
              justify-content: center;
              background: #000;
              touch-action: none;
            }
            #rtcVideo, #mjpegImg {
              width: 100%;
              height: 100%;
              object-fit: contain;
              background: #000;
              display: none;
            }
            #rtcVideo.active, #mjpegImg.active {
              display: block;
            }
            #hudToggle {
              position: fixed;
              top: env(safe-area-inset-top, 10px);
              right: 12px;
              width: 34px;
              height: 34px;
              border-radius: 999px;
              border: 1px solid rgba(255, 255, 255, 0.2);
              background: rgba(28, 28, 30, 0.55);
              color: #fff;
              font-size: 16px;
              display: flex;
              align-items: center;
              justify-content: center;
              z-index: 20;
            }
            #hud {
              position: fixed;
              top: env(safe-area-inset-top, 12px);
              left: 50%;
              transform: translateX(-50%);
              display: flex;
              align-items: center;
              flex-wrap: nowrap;
              gap: 8px;
              padding: 8px 14px;
              border-radius: 999px;
              background: rgba(28, 28, 30, 0.9);
              border: 1px solid rgba(255, 255, 255, 0.16);
              font-size: 12px;
              white-space: nowrap;
              opacity: 0;
              pointer-events: none;
              transition: opacity 0.2s ease;
              z-index: 19;
            }
            #hud.visible {
              opacity: 1;
              pointer-events: auto;
            }
            #hud button {
              border: none;
              border-radius: 999px;
              padding: 5px 10px;
              font-size: 12px;
              font-weight: 600;
              color: #fff;
              background: #0a84ff;
            }
            #hud button.secondary {
              background: rgba(255, 255, 255, 0.18);
            }
            #hud button.activeMode {
              background: #30d158;
              color: #000;
            }
            #status { color: #a1a1a6; }
            #metrics { color: #64d2ff; font-variant-numeric: tabular-nums; }
          </style>
        </head>
        <body>
          <div id="stage">
            <video id="rtcVideo" autoplay playsinline muted></video>
            <img id="mjpegImg" alt="Mac Extended Display">
          </div>
          <button id="hudToggle" type="button" aria-label="Menu">⋯</button>
          <div id="hud">
            <span id="modeBadge">WebRTC H.264</span>
            <span id="metrics">\(config.width)x\(config.height)</span>
            <span id="status">接続中...</span>
            <button id="touchMode" class="activeMode" type="button">操作: スクロール</button>
            <button id="fullscreenBtn" class="secondary" type="button">全画面</button>
            <button id="toggleMode" class="secondary" type="button">MJPEG切替</button>
            <button id="reconnect" type="button">再接続</button>
          </div>
          <div id="tip" style="position:fixed;bottom:14px;left:50%;transform:translateX(-50%);padding:6px 12px;border-radius:999px;background:rgba(28,28,30,0.88);border:1px solid rgba(255,255,255,0.16);font-size:12px;color:#e5e5ea;opacity:0;pointer-events:none;transition:opacity 0.2s ease;z-index:20;white-space:nowrap;">共有 →「ホーム画面に追加」で完全全画面表示できます</div>
          <script>
            (function () {
              var defaultMode = '\(config.mode.rawValue)';
              var inputEnabled = \(config.inputEnabled ? "true" : "false");
              var baseRes = '\(config.width)x\(config.height)';
              var stage = document.getElementById('stage');
              var video = document.getElementById('rtcVideo');
              var img = document.getElementById('mjpegImg');
              var hud = document.getElementById('hud');
              var hudToggle = document.getElementById('hudToggle');
              var modeBadge = document.getElementById('modeBadge');
              var metrics = document.getElementById('metrics');
              var status = document.getElementById('status');
              var touchBtn = document.getElementById('touchMode');
              var fullscreenBtn = document.getElementById('fullscreenBtn');
              var tip = document.getElementById('tip');
              var toggleBtn = document.getElementById('toggleMode');
              var reconnectBtn = document.getElementById('reconnect');
              var tipTimer = null;

              function showTip(message, ms) {
                if (message) tip.textContent = message;
                tip.style.opacity = '1';
                if (tipTimer) clearTimeout(tipTimer);
                tipTimer = setTimeout(function () { tip.style.opacity = '0'; }, ms || 4500);
              }

              var currentMode = defaultMode;
              var touchModes = ['scroll', 'drag', 'off'];
              var touchLabels = { scroll: '操作: スクロール', drag: '操作: ドラッグ', off: '操作: OFF' };
              var touchModeIndex = inputEnabled ? 0 : 2;
              var pc = null;
              var ws = null;
              var wsRetryTimer = null;
              var hideTimer = null;
              var retryTimer = null;
              var statsTimer = null;
              var lastBytes = 0;
              var lastStatsTime = 0;

              function currentTouchMode() { return touchModes[touchModeIndex]; }

              function updateTouchUI() {
                var m = currentTouchMode();
                touchBtn.textContent = touchLabels[m];
                if (m === 'off') {
                  touchBtn.classList.remove('activeMode');
                  touchBtn.classList.add('secondary');
                } else {
                  touchBtn.classList.add('activeMode');
                  touchBtn.classList.remove('secondary');
                }
              }

              function showHUD(autoHide) {
                hud.classList.add('visible');
                if (hideTimer) clearTimeout(hideTimer);
                if (autoHide) {
                  hideTimer = setTimeout(function () {
                    hud.classList.remove('visible');
                  }, 4000);
                }
              }

              function clearTimers() {
                if (retryTimer) { clearTimeout(retryTimer); retryTimer = null; }
                if (statsTimer) { clearInterval(statsTimer); statsTimer = null; }
              }

              function stopAll() {
                clearTimers();
                if (pc) {
                  try { pc.onconnectionstatechange = null; pc.oniceconnectionstatechange = null; pc.ontrack = null; pc.close(); } catch (e) {}
                  pc = null;
                }
                video.srcObject = null;
                video.classList.remove('active');
                img.src = '';
                img.classList.remove('active');
              }

              function updateModeUI() {
                if (currentMode === 'webrtc') {
                  modeBadge.textContent = 'WebRTC H.264';
                  toggleBtn.textContent = 'MJPEG切替';
                } else {
                  modeBadge.textContent = 'MJPEG';
                  toggleBtn.textContent = 'WebRTC切替';
                }
              }

              // WebSocket 再接続時にサーバー側設定が変わっていた場合（解像度切替後など）は自動リロードで整合させる。
              function checkServerConfigAndReload() {
                fetch('/health', { cache: 'no-store' })
                  .then(function (res) { return res.ok ? res.json() : null; })
                  .then(function (info) {
                    if (!info) return;
                    if (info.width !== \(config.width) || info.height !== \(config.height) || info.fps !== \(config.fps)) {
                      location.reload();
                    }
                  })
                  .catch(function () {});
              }

              function connectWebSocket() {
                if (wsRetryTimer) { clearTimeout(wsRetryTimer); wsRetryTimer = null; }
                try {
                  var proto = location.protocol === 'https:' ? 'wss:' : 'ws:';
                  var socket = new WebSocket(proto + '//' + location.host + '/ws');
                  ws = socket;
                  socket.onopen = function () {
                    checkServerConfigAndReload();
                  };
                  socket.onmessage = function (event) {
                    try {
                      var msg = JSON.parse(event.data);
                      if (msg && msg.type === 'reload') {
                        status.textContent = '解像度切替中...';
                        setTimeout(function () { location.reload(); }, 900);
                      }
                    } catch (e) {}
                  };
                  socket.onclose = function () {
                    if (ws === socket) {
                      ws = null;
                      wsRetryTimer = setTimeout(connectWebSocket, 1500);
                    }
                  };
                  socket.onerror = function () {
                    try { socket.close(); } catch (e) {}
                  };
                } catch (e) {}
              }

              function sendInput(payload) {
                if (!ws || ws.readyState !== 1) return;
                if (currentTouchMode() === 'off') return;
                try { ws.send(JSON.stringify(payload)); } catch (e) {}
              }

              // `object-fit: contain` で生じる上下/左右のレターボックスを除いた実際の映像描画領域を基準に 0〜1 へ正規化する。
              function getNormalizedPoint(touch) {
                var el = currentMode === 'webrtc' ? video : img;
                var rect = el.getBoundingClientRect();
                var natW = currentMode === 'webrtc' ? (video.videoWidth || \(config.width)) : (img.naturalWidth || \(config.width));
                var natH = currentMode === 'webrtc' ? (video.videoHeight || \(config.height)) : (img.naturalHeight || \(config.height));
                if (!rect.width || !rect.height || !natW || !natH) return null;

                var mediaAspect = natW / natH;
                var rectAspect = rect.width / rect.height;
                var renderW, renderH, offsetX, offsetY;
                if (mediaAspect > rectAspect) {
                  renderW = rect.width;
                  renderH = rect.width / mediaAspect;
                  offsetX = rect.left;
                  offsetY = rect.top + (rect.height - renderH) / 2;
                } else {
                  renderH = rect.height;
                  renderW = rect.height * mediaAspect;
                  offsetX = rect.left + (rect.width - renderW) / 2;
                  offsetY = rect.top;
                }

                var x = (touch.clientX - offsetX) / renderW;
                var y = (touch.clientY - offsetY) / renderH;
                x = Math.max(0, Math.min(1, x));
                y = Math.max(0, Math.min(1, y));
                return { x: x, y: y };
              }

              var gesture = null;
              stage.addEventListener('touchstart', function (e) {
                if (currentMode === 'webrtc' && video.paused) {
                  video.play().catch(function () {});
                }
                if (currentTouchMode() === 'off') return;
                if (e.touches.length === 1) {
                  var p = getNormalizedPoint(e.touches[0]);
                  if (!p) return;
                  gesture = {
                    startX: e.touches[0].clientX,
                    startY: e.touches[0].clientY,
                    lastX: e.touches[0].clientX,
                    lastY: e.touches[0].clientY,
                    moved: false,
                    point: p,
                    isDragging: false
                  };
                  if (currentTouchMode() === 'drag') {
                    gesture.isDragging = true;
                    sendInput({ type: 'down', x: p.x, y: p.y });
                  }
                } else if (e.touches.length === 2) {
                  gesture = {
                    twoFinger: true,
                    lastY: (e.touches[0].clientY + e.touches[1].clientY) / 2,
                    lastX: (e.touches[0].clientX + e.touches[1].clientX) / 2
                  };
                }
              }, { passive: true });

              stage.addEventListener('touchmove', function (e) {
                if (!gesture || currentTouchMode() === 'off') return;
                if (gesture.twoFinger && e.touches.length === 2) {
                  var avgY = (e.touches[0].clientY + e.touches[1].clientY) / 2;
                  var avgX = (e.touches[0].clientX + e.touches[1].clientX) / 2;
                  var dy2 = (avgY - gesture.lastY) * 2.0;
                  var dx2 = (avgX - gesture.lastX) * 2.0;
                  gesture.lastY = avgY;
                  gesture.lastX = avgX;
                  sendInput({ type: 'scroll', dx: dx2, dy: dy2 });
                  return;
                }
                if (e.touches.length !== 1) return;
                var t = e.touches[0];
                var p = getNormalizedPoint(t);
                if (!p) return;
                var dx = t.clientX - gesture.lastX;
                var dy = t.clientY - gesture.lastY;
                var dist = Math.hypot(t.clientX - gesture.startX, t.clientY - gesture.startY);
                if (dist > 6) gesture.moved = true;
                gesture.lastX = t.clientX;
                gesture.lastY = t.clientY;
                gesture.point = p;

                if (gesture.isDragging) {
                  sendInput({ type: 'drag', x: p.x, y: p.y });
                } else if (gesture.moved) {
                  sendInput({ type: 'scroll', x: p.x, y: p.y, dx: dx * 1.8, dy: dy * 1.8 });
                }
              }, { passive: true });

              stage.addEventListener('touchend', function () {
                if (!gesture || currentTouchMode() === 'off') return;
                if (gesture.isDragging) {
                  sendInput({ type: 'up', x: gesture.point.x, y: gesture.point.y });
                } else if (!gesture.twoFinger && !gesture.moved && gesture.point) {
                  sendInput({ type: 'click', x: gesture.point.x, y: gesture.point.y });
                }
                gesture = null;
              }, { passive: true });

              function startStatsPolling() {
                lastBytes = 0;
                lastStatsTime = Date.now();
                statsTimer = setInterval(function () {
                  if (!pc) return;
                  pc.getStats().then(function (stats) {
                    stats.forEach(function (report) {
                      if (report.type === 'inbound-rtp' && report.kind === 'video') {
                        var now = Date.now();
                        var elapsed = (now - lastStatsTime) / 1000;
                        var bytes = report.bytesReceived || 0;
                        var kbps = elapsed > 0 && lastBytes > 0
                          ? Math.round(((bytes - lastBytes) * 8) / elapsed / 1000)
                          : 0;
                        lastBytes = bytes;
                        lastStatsTime = now;
                        var fps = report.framesPerSecond ? Math.round(report.framesPerSecond) : '-';
                        var w = video.videoWidth || \(config.width);
                        var h = video.videoHeight || \(config.height);
                        metrics.textContent = w + 'x' + h + ' · ' + fps + 'fps' + (kbps > 0 ? ' · ' + (kbps / 1000).toFixed(1) + 'Mbps' : '');
                      }
                    });
                  }).catch(function () {});
                }, 1500);
              }

              // Vanilla ICE のため、Offer をサーバーへ送る前に Candidate 収集完了（またはタイムアウト）を待機する。
              function waitForIceGathering(peer, timeoutMs) {
                return new Promise(function (resolve) {
                  if (peer.iceGatheringState === 'complete') {
                    resolve();
                    return;
                  }
                  var done = false;
                  function finish() {
                    if (done) return;
                    done = true;
                    peer.removeEventListener('icegatheringstatechange', onChange);
                    resolve();
                  }
                  function onChange() {
                    if (peer.iceGatheringState === 'complete') finish();
                  }
                  peer.addEventListener('icegatheringstatechange', onChange);
                  setTimeout(finish, timeoutMs);
                });
              }

              function connectWebRTC() {
                stopAll();
                currentMode = 'webrtc';
                updateModeUI();
                metrics.textContent = baseRes;
                status.textContent = 'WebRTC接続中...';

                if (typeof RTCPeerConnection === 'undefined') {
                  status.textContent = 'WebRTC非対応 -> MJPEG';
                  connectMJPEG();
                  return;
                }

                var peer = new RTCPeerConnection({ iceServers: [] });
                pc = peer;
                peer.addTransceiver('video', { direction: 'recvonly' });

                peer.ontrack = function (event) {
                  var stream = event.streams && event.streams[0];
                  video.srcObject = stream ? stream : new MediaStream([event.track]);
                  video.classList.add('active');
                  var playPromise = video.play();
                  if (playPromise && playPromise.catch) {
                    playPromise.catch(function () { showHUD(false); });
                  }
                };

                function onStateChange() {
                  var state = peer.iceConnectionState || peer.connectionState;
                  if (state === 'connected' || state === 'completed') {
                    status.textContent = '接続済み';
                    startStatsPolling();
                  } else if (state === 'failed' || state === 'disconnected') {
                    status.textContent = '切断（再接続待ち）';
                    showHUD(false);
                    clearTimers();
                    retryTimer = setTimeout(connectWebRTC, 1500);
                  }
                }
                peer.oniceconnectionstatechange = onStateChange;
                peer.onconnectionstatechange = onStateChange;

                peer.createOffer()
                  .then(function (offer) { return peer.setLocalDescription(offer); })
                  .then(function () { return waitForIceGathering(peer, 1200); })
                  .then(function () {
                    return fetch('/offer', {
                      method: 'POST',
                      headers: { 'Content-Type': 'application/json' },
                      body: JSON.stringify({ sdp: peer.localDescription.sdp })
                    });
                  })
                  .then(function (res) {
                    if (!res.ok) throw new Error('HTTP ' + res.status);
                    return res.json();
                  })
                  .then(function (answer) {
                    if (pc !== peer) return;
                    return peer.setRemoteDescription(new RTCSessionDescription(answer));
                  })
                  .catch(function () {
                    if (pc !== peer) return;
                    status.textContent = 'WebRTC失敗 -> MJPEG切替';
                    showHUD(false);
                    retryTimer = setTimeout(connectMJPEG, 1000);
                  });
              }

              function connectMJPEG() {
                stopAll();
                currentMode = 'mjpeg';
                updateModeUI();
                metrics.textContent = baseRes + ' · \(config.fps)fps';
                status.textContent = 'MJPEG接続中...';
                img.classList.add('active');
                img.src = '/stream?t=' + Date.now();
              }

              function connect(mode) {
                if (mode === 'mjpeg') connectMJPEG();
                else connectWebRTC();
              }

              img.addEventListener('load', function () {
                if (currentMode === 'mjpeg') status.textContent = '接続済み';
              });

              img.addEventListener('error', function () {
                if (currentMode !== 'mjpeg') return;
                status.textContent = '切断（再接続待ち）';
                showHUD(false);
                retryTimer = setTimeout(connectMJPEG, 1500);
              });

              hudToggle.addEventListener('click', function (e) {
                e.stopPropagation();
                if (hud.classList.contains('visible')) hud.classList.remove('visible');
                else showHUD(true);
              });

              touchBtn.addEventListener('click', function (e) {
                e.stopPropagation();
                touchModeIndex = (touchModeIndex + 1) % touchModes.length;
                updateTouchUI();
                showHUD(true);
              });

              toggleBtn.addEventListener('click', function (e) {
                e.stopPropagation();
                connect(currentMode === 'webrtc' ? 'mjpeg' : 'webrtc');
                showHUD(true);
              });

              reconnectBtn.addEventListener('click', function (e) {
                e.stopPropagation();
                connect(currentMode);
                showHUD(true);
              });

              fullscreenBtn.addEventListener('click', function (e) {
                e.stopPropagation();
                if (document.fullscreenElement || document.webkitFullscreenElement) {
                  if (document.exitFullscreen) document.exitFullscreen();
                  else if (document.webkitExitFullscreen) document.webkitExitFullscreen();
                  return;
                }
                if (stage.requestFullscreen) {
                  stage.requestFullscreen().catch(function () {
                    if (currentMode === 'webrtc' && video.webkitEnterFullscreen) video.webkitEnterFullscreen();
                    else showTip();
                  });
                } else if (stage.webkitRequestFullscreen) {
                  try { stage.webkitRequestFullscreen(); } catch (err) {
                    if (currentMode === 'webrtc' && video.webkitEnterFullscreen) video.webkitEnterFullscreen();
                    else showTip();
                  }
                } else if (currentMode === 'webrtc' && video.webkitEnterFullscreen) {
                  try { video.webkitEnterFullscreen(); } catch (err) { showTip(); }
                } else {
                  showTip();
                }
              });

              updateTouchUI();
              connectWebSocket();
              connect(defaultMode);
              if (!window.navigator.standalone) {
                showTip('共有 →「ホーム画面に追加」で完全全画面表示できます', 6000);
              }
            })();
          </script>
        </body>
        </html>
        """
    }
}
