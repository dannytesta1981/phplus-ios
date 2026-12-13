"""Synthetic HTTPS provider/portal routes. No real account or verification."""
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
from pathlib import Path
import ssl
import socket
import re
import json
class Fixture(BaseHTTPRequestHandler):
    system_video_played = False
    system_session_retained = False
    def redirect(self, destination, code=302):
        self.send_response(code)
        self.send_header('Location',destination)
        self.send_header('Content-Length','0')
        self.end_headers()
    def do_POST(self):
        self.rfile.read(int(self.headers.get('Content-Length','0')))
        if self.path == '/verify-submit':
            return self.redirect('https://localhost:8843/scan-complete',303)
        self.send_error(404)
    def do_GET(self):
        if self.path in ['/system-browser-session-status','/system-browser-session-observed/new','/system-browser-session-observed/retained']:
            if self.path == '/system-browser-session-observed/retained':
                Fixture.system_session_retained = True
                print('SYSTEM_BROWSER_CONTROLLED_SESSION_RETAINED',flush=True)
            body=json.dumps({'retained':Fixture.system_session_retained}).encode()
            self.send_response(200)
            self.send_header('Content-Type','application/json')
            self.send_header('Cache-Control','no-store')
            self.send_header('Content-Length',str(len(body)))
            self.end_headers();self.wfile.write(body)
            return
        if self.path in ['/system-browser-status','/system-browser-played']:
            if self.path == '/system-browser-played':
                Fixture.system_video_played = True
                print('SYSTEM_BROWSER_CONTROLLED_VIDEO_PLAYING',flush=True)
            body=json.dumps({'played':Fixture.system_video_played}).encode()
            self.send_response(200)
            self.send_header('Content-Type','application/json')
            self.send_header('Cache-Control','no-store')
            self.send_header('Content-Length',str(len(body)))
            self.end_headers();self.wfile.write(body)
            return
        if self.path == '/network-error':
            self.connection.shutdown(socket.SHUT_RDWR)
            self.connection.close()
            return
        if self.path == '/verify-start':
            return self.redirect('https://127.0.0.1:8843/verify-hop')
        if self.path == '/verify-hop':
            return self.redirect('https://localhost:8843/scan-complete')
        if self.path == '/profile-video.mp4' and not ('Version/' in self.headers.get('User-Agent','') and 'Safari/' in self.headers.get('User-Agent','')):
            body=b'Unsupported synthetic fixture for the standard profile'
            self.send_response(200)
            self.send_header('Content-Type','application/octet-stream')
            self.send_header('Content-Length',str(len(body)))
            self.send_header('Cache-Control','no-store')
            self.end_headers();self.wfile.write(body)
            return
        if self.path in ['/preview.mp4','/profile-video.mp4']:
            body=Path('Tests/preview.mp4').read_bytes()
            total=len(body)
            match=re.fullmatch(r'bytes=(\d+)-(\d*)',self.headers.get('Range',''))
            if match:
                start=int(match[1]); end=min(int(match[2]) if match[2] else total-1,total-1)
                if start>=total:
                    self.send_error(416); return
                body=body[start:end+1]
                self.send_response(206)
                self.send_header('Content-Range',f'bytes {start}-{end}/{total}')
            else:self.send_response(200)
            self.send_header('Accept-Ranges','bytes')
            self.send_header('Content-Type','video/mp4')
            self.send_header('Content-Length',str(len(body)))
            self.end_headers(); self.wfile.write(body)
            return
        else:
            extra=''
            if self.path == '/capture-context':
                extra='''<script>window.webkit.messageHandlers.fixtureCapture.postMessage('context')</script><iframe allow="camera; microphone" src="https://127.0.0.1:8843/capture-frame"></iframe>'''
            elif self.path == '/capture-frame':
                extra='''<script>window.webkit.messageHandlers.fixtureCapture.postMessage('context')</script>'''
            elif self.path == '/system-browser-preview':
                extra='''<video id="systemPreview" autoplay muted playsinline loop src="/preview.mp4"></video><script>
                const hadSession=document.cookie.includes('system_fixture=kept') && localStorage.getItem('system_fixture')==='kept';
                localStorage.setItem('system_fixture','kept');
                fetch('/system-browser-session-observed/'+(hadSession?'retained':'new'),{cache:'no-store',keepalive:true});
                const v=document.getElementById('systemPreview');
                v.addEventListener('playing',()=>fetch('/system-browser-played',{cache:'no-store',keepalive:true}),{once:true});
                </script>'''
            elif self.path == '/profile-player':
                extra='<video id="profileVideo" muted playsinline preload="auto" src="/profile-video.mp4"></video>'
            elif self.path == '/gesture-context':
                extra='''<iframe title="Synthetic media policy frame" allow="autoplay; encrypted-media; fullscreen" src="/diagnostic-frame"></iframe>
                <div id="horizontalSlider" style="width:320px;height:80px;touch-action:pan-y;background:#ddd">Synthetic horizontal slider</div>
                <script>
                window.sliderMoves=0;window.sliderEnded=false;
                const slider=document.getElementById('horizontalSlider');
                slider.addEventListener('pointermove',()=>window.sliderMoves++);
                slider.addEventListener('pointerup',()=>window.sliderEnded=true);
                </script>'''
            elif self.path == '/preview':
                extra='''<video id="preview" muted playsinline loop preload="auto" src="/preview.mp4"></video>'''
            elif self.path == '/source-diagnostics':
                extra='''<video id="sourceVideo" muted playsinline preload="auto"><source src="/preview.mp4" type='video/mp4; codecs="avc1.42E01E, mp4a.40.2"'></video>
                <script>window.siteSupportCheck=document.createElement('video').canPlayType('application/vnd.apple.mpegurl; codecs="avc1.42E01E, mp4a.40.2"')</script>'''
            body=('''<!doctype html><html><head><meta name="viewport" content="width=device-width, initial-scale=1"></head><body><p id="fixtureReady">Synthetic phplus test fixture</p>'''+extra+'''<div style="height:5000px">Scroll test</div></body></html>''').encode()
            content='text/html; charset=utf-8'
        self.send_response(200)
        self.send_header('Content-Type',content)
        self.send_header('Content-Length',str(len(body)))
        self.send_header('Cache-Control','no-store')
        if self.path == '/system-browser-preview':
            self.send_header('Set-Cookie','system_fixture=kept; Max-Age=3600; Path=/; Secure; SameSite=Lax')
        self.end_headers();self.wfile.write(body)
server=ThreadingHTTPServer(('127.0.0.1',8843),Fixture)
context=ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
context.load_cert_chain('/tmp/phplus-fixture.crt','/tmp/phplus-fixture.key')
server.socket=context.wrap_socket(server.socket,server_side=True)
server.serve_forever()
