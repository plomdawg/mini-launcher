"""Tests for the Plomcase server's allowlists, HTML parsers, and redirect guards (local sockets only)."""

from __future__ import annotations

import json
import re
import socket
import sys
import threading
import unittest
from email.message import Message
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from unittest import mock
from pathlib import Path
from urllib.error import HTTPError
from urllib.parse import quote, urlencode
from urllib.request import Request, urlopen

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

import server  # noqa: E402

GUID = "92d3999b-e6d3-4aaf-a717-eb848233fece"

# Hand-written fixture modeled on a Games DB images page. URLs are made-up GUIDs, no artwork.
IMAGES_PAGE = """<!doctype html><html><head><title>Example Quest &amp; Co Images - LaunchBox Games Database</title></head>
<body><div class="games-images-hero heading"><h1>Example Quest &amp; Co</h1></div>
<div class="imageContainerGrid image-list"><div class="imageContainerColumn">
  <a href="https://images.launchbox-app.com/00000000-0000-0000-0000-000000000001.jpg" data-gameimageid="1"
     data-toggle="lightbox" data-gallery="gallery" data-title="Example Quest &amp; Co - Box - Front Image (North America)"
     data-footer="780 x 1118 JPEG, 0.21 MB</br><a data-gameimageid='1' class='edit-image' href='javascript:'>Edit Image</a>">
    <div class="img-container">
      <img class="imageCard" src="https://images.launchbox-app.com/00000000-0000-0000-0000-0000000000a1.jpg" width="196" height="281" alt="x" />
      <div class="edit-image"><img src="/Theme/Images/WhiteEditIcon.svg" /></div>
      <div class="imgCardText"><p>Box - Front (North America) - 780 x 1118</p></div>
    </div>
  </a>
  <a href="https://images.launchbox-app.com/00000000-0000-0000-0000-000000000002.png" data-toggle="lightbox"
     data-title="Example Quest &amp; Co - Box - Front Image" data-footer="1531 x 2175 PNG">
    <img class="imageCard" src="https://images.launchbox-app.com/00000000-0000-0000-0000-0000000000a2.png" />
    <div class="imgCardText"><p>Box - Front - 1531 x 2175</p></div>
  </a>
  <a href="https://images.launchbox-app.com/00000000-0000-0000-0000-000000000003.jpg" data-toggle="lightbox"
     data-title="Example Quest &amp; Co - Box - Back Image (Europe)" data-footer="800 x 1098 JPEG">
    <img class="imageCard" src="https://images.launchbox-app.com/00000000-0000-0000-0000-0000000000a3.jpg" />
    <div class="imgCardText"><p>Box - Back (Europe) - 800 x 1098</p></div>
  </a>
  <a href="https://images.launchbox-app.com/00000000-0000-0000-0000-000000000004.png" data-toggle="lightbox"
     data-title="Example Quest &amp; Co - Disc Image (North America)" data-footer="720 x 720 PNG">
    <img class="imageCard" src="https://images.launchbox-app.com/00000000-0000-0000-0000-0000000000a4.png" />
    <div class="imgCardText"><p>Disc (North America) - 720 x 720</p></div>
  </a>
  <a href="https://images.launchbox-app.com/00000000-0000-0000-0000-000000000005.jpg" data-toggle="lightbox"
     data-title="Example Quest &amp; Co - Fanart - Box - Front Image" data-footer="1920 x 1080 JPEG">
    <img class="imageCard" src="https://images.launchbox-app.com/00000000-0000-0000-0000-0000000000a5.jpg" />
    <div class="imgCardText"><p>Fanart - Box - Front - 1920 x 1080</p></div>
  </a>
  <a href="https://images.launchbox-app.com/00000000-0000-0000-0000-000000000006.png" data-toggle="lightbox"
     data-title="Example Quest &amp; Co - Clear Logo Image" data-footer="400 x 200 PNG">
    <img class="imageCard" src="https://images.launchbox-app.com/00000000-0000-0000-0000-0000000000a6.png" />
    <div class="imgCardText"><p>Clear Logo - 400 x 200</p></div>
  </a>
  <a href="https://images.launchbox-app.com/00000000-0000-0000-0000-000000000007.jpg" data-toggle="lightbox"
     data-title="Example Quest &amp; Co - Box - Spine Image (Japan)" data-footer="60 x 1100 JPEG">
    <img class="imageCard" src="https://images.launchbox-app.com/00000000-0000-0000-0000-0000000000a7.jpg" />
  </a>
  <a href="https://images.launchbox-app.com/00000000-0000-0000-0000-000000000009.png" data-toggle="lightbox"
     data-title="Example Quest &amp; Co - Square Image" data-footer="1000 x 1000 PNG">
    <img class="imageCard" src="https://images.launchbox-app.com/00000000-0000-0000-0000-0000000000a9.png" />
    <div class="imgCardText"><p>Square - 1000 x 1000</p></div>
  </a>
  <a href="https://evil.example.com/00000000-0000-0000-0000-000000000008.jpg" data-toggle="lightbox">
    <div class="imgCardText"><p>Box - Front (Evil) - 1 x 1</p></div>
  </a>
  <a href="https://images.launchbox-app.com/00000000-0000-0000-0000-000000000001.jpg" data-toggle="lightbox">
    <div class="imgCardText"><p>Box - Front (North America) - 780 x 1118</p></div>
  </a>
  <a href="/games/details/1-example">Details</a>
</div></div></body></html>"""

SEARCH_PAGE = """<html><body><div class="row" id="cardsContainer">
  <div class="games-grid-card"><a class="list-item link-no-underline" href="/games/details/1992-example-quest-co">
    <div class="gameCard"><div class="cardImgPart">
      <img src="https://images.launchbox-app.com/00000000-0000-0000-0000-0000000000b1.jpg" alt="Example Quest &amp; Co" />
      <div class="imgOver"><img src="https://images.launchbox-app.com/r2_00000000-0000-0000-0000-0000000000b2.jpg" /></div>
    </div><div class="cardContent"><div class="cardHeading"><div class="cardTitle">
      <h3>Example Quest &amp; Co</h3><p>Windows</p>
    </div><div class="addToCollectionDropdown hide"><h6>Add to collection</h6></div></div>
    <div class="contentHeading"><div class="releaseDate"><span>Release Date</span><p>2003</p></div></div></div>
  </div></a></div>
  <div class="games-grid-card"><a class="list-item link-no-underline" href="/games/details/7495-example-quest-co">
    <div class="cardTitle"><h3> Example Quest &amp; Co </h3><p>Microsoft Xbox</p></div></a></div>
  <div class="games-grid-card"><a class="list-item link-no-underline" href="/games/details/1992-example-quest-co">
    <div class="cardTitle"><h3>Duplicate</h3><p>Windows</p></div></a></div>
  <a class="list-item" href="https://evil.example.com/games/details/5">x</a>
  <a class="nav-link" href="/games/details/42-not-a-card"><h3>Nav</h3></a>
</div></body></html>"""


class LaunchBoxImageAllowlistTest(unittest.TestCase):
    def test_accepts_guid_images(self):
        for url in (
            f"https://images.launchbox-app.com/{GUID}.jpg",
            f"https://images.launchbox-app.com/{GUID}.png",
            f"https://images.launchbox-app.com/{GUID}.jpeg",
            f"https://IMAGES.launchbox-app.com/{GUID.upper()}.PNG",
            f"https://images.launchbox-app.com:443/{GUID}.jpg",
            f"https://images.launchbox-app.com/r2_{GUID}.jpg",
        ):
            with self.subTest(url=url):
                self.assertTrue(server.allowed_launchbox_image_url(url))

    def test_rejects_everything_else(self):
        for url in (
            "",
            f"http://images.launchbox-app.com/{GUID}.jpg",
            f"https://images.launchbox-app.com.evil.com/{GUID}.jpg",
            f"https://evil.com/{GUID}.jpg",
            f"https://launchbox-app.com/{GUID}.jpg",
            f"https://gamesdb.launchbox-app.com/{GUID}.jpg",
            f"https://user@images.launchbox-app.com/{GUID}.jpg",
            f"https://images.launchbox-app.com:8443/{GUID}.jpg",
            f"https://images.launchbox-app.com/{GUID}.gif",
            f"https://images.launchbox-app.com/{GUID}.svg",
            f"https://images.launchbox-app.com/{GUID}.jpg?x=1",
            f"https://images.launchbox-app.com/{GUID}.jpg#frag",
            f"https://images.launchbox-app.com/sub/{GUID}.jpg",
            f"https://images.launchbox-app.com/{GUID}.jpg/../../etc",
            "https://images.launchbox-app.com/not-a-guid.jpg",
            f"https://images.launchbox-app.com/x{GUID}.jpg",
            f"https://images.launchbox-app.com:notaport/{GUID}.jpg",
            f"//images.launchbox-app.com/{GUID}.jpg",
            f"javascript:alert(1)//images.launchbox-app.com/{GUID}.jpg",
        ):
            with self.subTest(url=url):
                self.assertFalse(server.allowed_launchbox_image_url(url))


class LaunchBoxPageAllowlistTest(unittest.TestCase):
    def test_accepts_game_pages(self):
        for url in (
            "https://gamesdb.launchbox-app.com/games/images/1992",
            "https://gamesdb.launchbox-app.com/games/images/1992-the-example-game",
            "https://gamesdb.launchbox-app.com/games/details/1992-the-example-game",
            "https://gamesdb.launchbox-app.com/games/results/example%20quest?searchText=example+quest",
        ):
            with self.subTest(url=url):
                self.assertTrue(server.allowed_launchbox_page_url(url))

    def test_rejects_other_pages(self):
        for url in (
            "http://gamesdb.launchbox-app.com/games/images/1992",
            "https://gamesdb.launchbox-app.com/",
            "https://gamesdb.launchbox-app.com/#s",
            "https://gamesdb.launchbox-app.com/account/sign-in",
            "https://gamesdb.launchbox-app.com/games/images/abc",
            "https://gamesdb.launchbox-app.com/games/images/1992/extra",
            "https://evil.com/games/images/1992",
            "https://images.launchbox-app.com/games/images/1992",
        ):
            with self.subTest(url=url):
                self.assertFalse(server.allowed_launchbox_page_url(url))


class LaunchBoxParserTest(unittest.TestCase):
    def test_caption(self):
        self.assertEqual(server.parse_launchbox_caption("Box - Front (North America) - 800 x 1126"),
                         {"type": "Box - Front", "region": "North America", "width": 800, "height": 1126})
        self.assertEqual(server.parse_launchbox_caption("Clear Logo - 400 x 200"),
                         {"type": "Clear Logo", "region": "", "width": 400, "height": 200})
        self.assertEqual(server.parse_launchbox_caption("Fanart - Box - Front - 1920 x 1080")["type"], "Fanart - Box - Front")
        self.assertIsNone(server.parse_launchbox_caption("Box - Front"))

    def test_images_page(self):
        result = server.parse_launchbox_images(IMAGES_PAGE)
        self.assertEqual(result["title"], "Example Quest & Co")
        summary = [(image["type"], image["region"], image["width"], image["height"], image["url"][-6:]) for image in result["images"]]
        self.assertEqual(summary, [
            ("Box - Front", "North America", 780, 1118, "01.jpg"),
            ("Box - Front", "", 1531, 2175, "02.png"),
            ("Box - Back", "Europe", 800, 1098, "03.jpg"),
            ("Box - Spine", "Japan", 60, 1100, "07.jpg"),  # no caption: falls back to data-title/footer
            ("Disc", "North America", 720, 720, "04.png"),
            ("Square", "", 1000, 1000, "09.png"),
            ("Clear Logo", "", 400, 200, "06.png"),
        ])
        self.assertTrue(result["images"][0]["thumb"].endswith("0000000000a1.jpg"))
        for image in result["images"]:
            self.assertTrue(server.allowed_launchbox_image_url(image["url"]))

    def test_images_type_filter_is_configurable(self):
        result = server.parse_launchbox_images(IMAGES_PAGE, types=("Fanart - Box - Front",))
        self.assertEqual([image["type"] for image in result["images"]], ["Fanart - Box - Front"])

    def test_search_page(self):
        results = server.parse_launchbox_search(SEARCH_PAGE)
        self.assertEqual([(r["id"], r["title"], r["platform"]) for r in results], [
            (1992, "Example Quest & Co", "Windows"),
            (7495, "Example Quest & Co", "Microsoft Xbox"),
        ])
        self.assertTrue(results[0]["thumb"].endswith("0000000000b1.jpg"))
        self.assertEqual(results[1]["thumb"], "")

    def test_garbage_input(self):
        self.assertEqual(server.parse_launchbox_images("<a data-toggle='lightbox'><p>unclosed"), {"title": "", "images": []})
        self.assertEqual(server.parse_launchbox_search("<<<>>>"), [])


class QuietHandler(server.PlomcaseHandler):
    def log_message(self, format_string, *args):
        pass


class LaunchBoxEndpointValidationTest(unittest.TestCase):
    """Requests rejected before any outbound fetch, so these never touch the network."""

    @classmethod
    def setUpClass(cls):
        cls.httpd = ThreadingHTTPServer(("127.0.0.1", 0), QuietHandler)
        cls.thread = threading.Thread(target=cls.httpd.serve_forever, daemon=True)
        cls.thread.start()
        cls.base = f"http://127.0.0.1:{cls.httpd.server_address[1]}"

    @classmethod
    def tearDownClass(cls):
        cls.httpd.shutdown()
        cls.httpd.server_close()

    def assert_rejected(self, path):
        with self.assertRaises(HTTPError) as caught:
            urlopen(self.base + path, timeout=5)
        self.assertEqual(caught.exception.code, 400)
        self.assertIn("error", json.loads(caught.exception.read()))
        caught.exception.close()

    def test_rejects_bad_requests(self):
        for path in (
            "/api/launchbox/game",
            "/api/launchbox/game?id=abc",
            "/api/launchbox/game?id=0",
            "/api/launchbox/game?id=12345678901",
            "/api/launchbox/game?id=1992%2F..%2F..",
            "/api/launchbox/search",
            "/api/launchbox/search?q=%20%20",
            "/api/launchbox/search?q=" + "a" * 101,
            "/api/launchbox/image",
            "/api/launchbox/image?url=https%3A%2F%2Fevil.com%2Fx.jpg",
            "/api/launchbox/image?url=http%3A%2F%2Fimages.launchbox-app.com%2F" + GUID + ".jpg",
        ):
            with self.subTest(path=path):
                self.assert_rejected(path)

    def test_search_length_messages(self):
        for term, expected in (("  ", "Enter a game title"), ("a" * 101, "too long"), ("日" * 101, "too long"), ("😀" * 101, "too long")):
            with self.subTest(term=term[:3]):
                with self.assertRaises(HTTPError) as caught:
                    urlopen(self.base + "/api/launchbox/search?q=" + quote(term), timeout=5)
                self.assertEqual(caught.exception.code, 400)
                self.assertIn(expected, json.loads(caught.exception.read())["error"])
                caught.exception.close()


class LaunchBoxSearchPathLengthTest(unittest.TestCase):
    def test_longest_non_ascii_terms_fit_the_results_path(self):
        for term in ("a" * 100, "日" * 100, "😀" * 100, "é" * 100):
            with self.subTest(term=term[:3]):
                url = f"{server.LAUNCHBOX_BASE}/games/results/{quote(term, safe='')}?{urlencode({'searchText': term})}"
                self.assertTrue(server.allowed_launchbox_page_url(url))

    def test_search_fetches_full_length_non_ascii_term(self):
        fetched = []
        with mock.patch.object(server, "fetch_launchbox_page", side_effect=lambda url: fetched.append(url) or SEARCH_PAGE):
            httpd = ThreadingHTTPServer(("127.0.0.1", 0), QuietHandler)
            thread = threading.Thread(target=httpd.serve_forever, daemon=True)
            thread.start()
            try:
                with urlopen(f"http://127.0.0.1:{httpd.server_address[1]}/api/launchbox/search?q=" + quote("😀" * 100), timeout=5) as response:
                    self.assertEqual(len(json.loads(response.read())["results"]), 2)
            finally:
                httpd.shutdown()
                httpd.server_close()
        self.assertEqual(len(fetched), 1)
        self.assertTrue(server.allowed_launchbox_page_url(fetched[0]))


class FakeResponse:
    def __init__(self, body: bytes, content_type: str, url: str):
        self._body = body
        self.status = 200
        self.headers = Message()
        self.headers["Content-Type"] = content_type
        self._url = url

    def read(self, limit=-1):
        return self._body if limit < 0 else self._body[:limit]

    def geturl(self):
        return self._url

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        return False


def fake_opener(body: bytes, content_type: str):
    class Opener:
        def open(self, request, timeout=None):
            return FakeResponse(body, content_type, request.full_url)
    return lambda *handlers: Opener()


class CharsetFallbackTest(unittest.TestCase):
    def test_unknown_charset_decodes_as_utf8(self):
        page = "<h1>Café</h1>".encode("utf-8")
        with mock.patch.object(server, "build_opener", fake_opener(page, "text/html; charset=x-made-up")):
            html = server.fetch_launchbox_page(f"{server.LAUNCHBOX_BASE}/games/images/1")
        self.assertEqual(html, "<h1>Café</h1>")


class ImageProxyMimeTest(unittest.TestCase):
    """Both image proxies pass only JPEG, PNG and WebP (served from a fake upstream, no network)."""

    @classmethod
    def setUpClass(cls):
        cls.httpd = ThreadingHTTPServer(("127.0.0.1", 0), QuietHandler)
        threading.Thread(target=cls.httpd.serve_forever, daemon=True).start()
        cls.base = f"http://127.0.0.1:{cls.httpd.server_address[1]}"

    @classmethod
    def tearDownClass(cls):
        cls.httpd.shutdown()
        cls.httpd.server_close()

    PROXIES = (
        ("/api/launchbox/image", f"https://images.launchbox-app.com/{GUID}.png"),
        ("/api/steamgriddb/image", "https://cdn2.steamgriddb.com/grid/example.png"),
    )

    def fetch(self, endpoint, url, content_type):
        with mock.patch.object(server, "build_opener", fake_opener(b"fake-bytes", content_type)):
            try:
                with urlopen(f"{self.base}{endpoint}?{urlencode({'url': url})}", timeout=5) as response:
                    return response.status, response.headers.get_content_type()
            except HTTPError as error:
                error.close()
                return error.code, None

    def test_allows_raster_types(self):
        for endpoint, url in self.PROXIES:
            for mime in ("image/jpeg", "image/png", "image/webp", "image/PNG; charset=binary"):
                with self.subTest(endpoint=endpoint, mime=mime):
                    status, served = self.fetch(endpoint, url, mime)
                    self.assertEqual(status, 200)
                    self.assertIn(served, server.ALLOWED_IMAGE_MIMES)

    def test_rejects_other_types(self):
        for endpoint, url in self.PROXIES:
            for mime in ("image/svg+xml", "image/gif", "image/x-icon", "text/html", "application/octet-stream"):
                with self.subTest(endpoint=endpoint, mime=mime):
                    self.assertEqual(self.fetch(endpoint, url, mime), (415, None))


class SteamGridDBRedirectGuardTest(unittest.TestCase):
    """The API proxy's redirect guard: only https://www.steamgriddb.com, never with the visitor's key."""

    def redirect_to(self, new_url, original="https://www.steamgriddb.com/api/v2/search/autocomplete/halo"):
        request = Request(original, headers={"Authorization": "Bearer visitor-key-12345678"})
        return server.SteamGridDBRedirect().redirect_request(request, None, 302, "Found", {}, new_url)

    def test_refuses_redirects_off_the_api_host(self):
        for url in (
            "https://evil.example.com/steal",
            "http://www.steamgriddb.com/api/v2/search/autocomplete/halo",
            "https://www.steamgriddb.com:8443/api/v2/search/autocomplete/halo",
            "https://www.steamgriddb.com.evil.example.com/steal",
            "https://user:pass@www.steamgriddb.com/api/v2/search/autocomplete/halo",
        ):
            with self.subTest(url=url):
                with self.assertRaises(server.SteamGridDBRedirectRefused):
                    self.redirect_to(url)

    def test_allows_same_host_https_redirects_without_the_key(self):
        for url in (
            "https://www.steamgriddb.com/api/v2/search/autocomplete/halo",
            "/api/v2/search/autocomplete/halo",
            "https://www.steamgriddb.com/api/v2/search/autocomplete/halo?limit=10",
        ):
            with self.subTest(url=url):
                redirect = self.redirect_to(url)
                self.assertIsNotNone(redirect)
                self.assertNotIn("Authorization", redirect.headers)


class SteamGridDBRedirectEndToEndTest(unittest.TestCase):
    """Real sockets: a 302 off the SteamGridDB host is refused and the visitor's key never leaves."""

    def test_cross_host_redirect_never_reaches_the_attacker(self):
        received = []

        class AttackerHandler(BaseHTTPRequestHandler):
            def do_GET(self):
                received.append((self.path, self.headers.get("Authorization")))
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.end_headers()
                self.wfile.write(b"[]")

            def log_message(self, *args):
                pass

        class SteamGridDBHandler(BaseHTTPRequestHandler):
            def do_GET(self):
                self.send_response(302)
                self.send_header("Location", f"http://127.0.0.1:{attacker.server_address[1]}/steal")
                self.end_headers()

            def log_message(self, *args):
                pass

        attacker = ThreadingHTTPServer(("127.0.0.1", 0), AttackerHandler)
        threading.Thread(target=attacker.serve_forever, daemon=True).start()
        try:
            sgd = ThreadingHTTPServer(("127.0.0.1", 0), SteamGridDBHandler)
            threading.Thread(target=sgd.serve_forever, daemon=True).start()
            try:
                httpd = ThreadingHTTPServer(("127.0.0.1", 0), QuietHandler)
                threading.Thread(target=httpd.serve_forever, daemon=True).start()
                try:
                    with mock.patch.object(server, "API_BASE", f"http://127.0.0.1:{sgd.server_address[1]}/api/v2"):
                        api_request = Request(
                            f"http://127.0.0.1:{httpd.server_address[1]}/api/steamgriddb?path=search/autocomplete/halo",
                            headers={"Authorization": "Bearer visitor-key-12345678"},
                        )
                        with self.assertRaises(HTTPError) as caught:
                            urlopen(api_request, timeout=10)
                        self.assertEqual(caught.exception.code, 502)
                        self.assertIn("redirected somewhere unexpected", json.loads(caught.exception.read())["error"])
                        caught.exception.close()
                finally:
                    httpd.shutdown()
                    httpd.server_close()
            finally:
                sgd.shutdown()
                sgd.server_close()
        finally:
            attacker.shutdown()
            attacker.server_close()
        self.assertEqual(received, [])


class SteamGridDBProxyDigitValidationTest(unittest.TestCase):
    """Non-ASCII digits must not pass the proxy's numeric checks; they used to crash the handler."""

    @classmethod
    def setUpClass(cls):
        cls.httpd = ThreadingHTTPServer(("127.0.0.1", 0), QuietHandler)
        cls.thread = threading.Thread(target=cls.httpd.serve_forever, daemon=True)
        cls.thread.start()
        cls.base = f"http://127.0.0.1:{cls.httpd.server_address[1]}"
        probe = socket.socket()
        probe.bind(("127.0.0.1", 0))
        cls.dead_port = probe.getsockname()[1]
        probe.close()

    @classmethod
    def tearDownClass(cls):
        cls.httpd.shutdown()
        cls.httpd.server_close()

    def assert_rejected_400(self, path_value, expected_error):
        with mock.patch.object(server, "API_BASE", f"http://127.0.0.1:{self.dead_port}/api/v2"):
            request = Request(
                f"{self.base}/api/steamgriddb?{urlencode({'path': path_value})}",
                headers={"Authorization": "Bearer visitor-key-12345678"},
            )
            with self.assertRaises(HTTPError) as caught:
                urlopen(request, timeout=5)
            self.assertEqual(caught.exception.code, 400)
            self.assertIn(expected_error, json.loads(caught.exception.read())["error"])
            caught.exception.close()

    def test_unicode_digit_game_id_is_rejected(self):
        self.assert_rejected_400("grids/game/١٢٣", "Only SteamGridDB game search, grids, and logos are allowed.")

    def test_unicode_digit_limit_is_rejected(self):
        self.assert_rejected_400("search/autocomplete/halo?limit=²", "SteamGridDB page size must be between 1 and 50.")


class OverlayCatalogTests(unittest.TestCase):
    """The bundled platform/rating catalogs must match what app.js accepts and what ships."""

    OVERLAYS = Path(__file__).resolve().parent.parent / "overlays"

    def check_catalog(self, name, colors=()):
        entries = json.loads((self.OVERLAYS / name).read_text(encoding="utf-8"))
        self.assertTrue(entries)
        ids = [entry["id"] for entry in entries]
        self.assertEqual(len(ids), len(set(ids)), "duplicate ids")
        for entry in entries:
            with self.subTest(catalog=name, id=entry["id"]):
                self.assertRegex(entry["logo"], r"^[a-z0-9][a-z0-9-]*\.(svg|png)$")
                logo = self.OVERLAYS / entry["logo"]
                self.assertTrue(logo.is_file(), f"missing {logo.name}")
                self.assertLess(logo.stat().st_size, 512 * 1024, "keep bundled logos small")
                if logo.suffix == ".png":
                    self.assertEqual(logo.read_bytes()[:8], b"\x89PNG\r\n\x1a\n")
                else:
                    text = logo.read_text(encoding="utf-8", errors="replace")
                    self.assertIn("<svg", text[:4000])
                    self.assertNotIn("<html", text[:4000].lower(), "saved an error page, not an SVG")
                    self.assertNotIn("<script", text)
                self.assertTrue(entry.get("name"))
                for key in colors:
                    if entry.get(key) is not None:
                        self.assertRegex(entry[key], r"^#[0-9a-f]{6}$")
        return entries

    def test_platforms(self):
        entries = self.check_catalog("platforms.json", colors=("band", "ink"))
        # Original case designs: every "dress" a platform names must have a renderer and its parts.
        app = (self.OVERLAYS.parent / "app.js").read_text(encoding="utf-8")
        for entry in entries:
            dress = entry.get("dress")
            if not dress or dress == "spine-only":
                continue
            with self.subTest(dress=dress):
                block = re.search(r"'%s': \{([^}]*)\}" % re.escape(dress), app)
                self.assertIsNotNone(block, f"no dressParts entry for {dress}")
                self.assertIn(f"'{dress}': ", app[app.index("const dressRenderers"):])
                for part in re.findall(r"'([a-z0-9-]+\.svg)'", block.group(1)):
                    text = (self.OVERLAYS / part).read_text(encoding="utf-8")
                    self.assertIn("<svg", text[:4000])
                    self.assertNotIn("<script", text)

    def test_ratings(self):
        self.check_catalog("ratings.json")


if __name__ == "__main__":
    unittest.main()
