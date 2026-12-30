#!/usr/bin/env python3
import io
import json
import mimetypes
import os
import tempfile
import unittest
import urllib.error
import urllib.parse
from unittest import mock

import sync_gitee_release as sync


class FakeResponse:
    def __init__(self, payload, status=200):
        self._raw = payload if isinstance(payload, bytes) else json.dumps(payload).encode("utf-8")
        self.status = status

    def __enter__(self):
        return self

    def __exit__(self, *args):
        return False

    def read(self):
        return self._raw

    def getcode(self):
        return self.status


def http_error(code, payload=b"{}"):
    if not isinstance(payload, bytes):
        payload = json.dumps(payload).encode("utf-8")
    return urllib.error.HTTPError("https://gitee.com/api/v5/test", code, "err", {}, io.BytesIO(payload))


class GiteeClientTests(unittest.TestCase):
    def setUp(self):
        self.token = "secret-token-123"
        self.client = sync.GiteeClient(self.token)

    def test_get_release_by_tag_404_returns_none_and_403_raises(self):
        with mock.patch.object(sync.urllib.request, "urlopen", side_effect=http_error(404, {"message": "not found"})):
            self.assertIsNone(self.client.get_release_by_tag("yyiln", "NEU-Better", "v0.5.4"))

        with mock.patch.object(sync.urllib.request, "urlopen", side_effect=http_error(403, {"message": "forbidden"})):
            with self.assertRaises(sync.GiteeApiError) as ctx:
                self.client.get_release_by_tag("yyiln", "NEU-Better", "v0.5.4")
            self.assertEqual(ctx.exception.status, 403)
            self.assertNotIn(self.token, str(ctx.exception))

    def test_create_release_posts_required_form_fields(self):
        captured = {}

        def fake_open(request, timeout=30):
            captured["url"] = request.full_url
            captured["method"] = request.get_method()
            captured["body"] = request.data.decode("utf-8")
            return FakeResponse({"id": 42, "tag_name": "v0.5.4"})

        with mock.patch.object(sync.urllib.request, "urlopen", side_effect=fake_open):
            result = self.client.create_release("yyiln", "NEU-Better", "v0.5.4", "abc1234", body="notes")

        self.assertEqual(result["id"], 42)
        self.assertEqual(captured["method"], "POST")
        self.assertNotIn(self.token, captured["url"])
        form = urllib.parse.parse_qs(captured["body"])
        self.assertEqual(form["access_token"], [self.token])
        self.assertEqual(form["tag_name"], ["v0.5.4"])
        self.assertEqual(form["target_commitish"], ["abc1234"])
        self.assertEqual(form["body"], ["notes"])

    def test_create_release_defaults_empty_body_to_non_empty_name_or_tag(self):
        bodies = []

        def fake_open(request, timeout=30):
            bodies.append(urllib.parse.parse_qs(request.data.decode("utf-8"))["body"][0])
            return FakeResponse({"id": 43})

        with mock.patch.object(sync.urllib.request, "urlopen", side_effect=fake_open):
            self.client.create_release("yyiln", "NEU-Better", "v0.5.3", "abc1234", body="", name="v0.5.3")
            self.client.create_release("yyiln", "NEU-Better", "v0.5.3", "abc1234", body="", name=None)

        self.assertEqual(bodies, ["v0.5.3", "v0.5.3"])

    def test_exception_redacts_token_from_body_and_url(self):
        with mock.patch.object(
            sync.urllib.request,
            "urlopen",
            side_effect=http_error(400, {"message": "bad access_token=" + self.token}),
        ):
            with self.assertRaises(sync.GiteeApiError) as ctx:
                self.client.get_repo("yyiln", "NEU-Better")
            self.assertNotIn(self.token, str(ctx.exception))
            self.assertNotIn(self.token, ctx.exception.body)

    def test_http_error_message_includes_redacted_body_summary_and_truncates(self):
        payload = {"message": "target_commitish invalid access_token=" + self.token, "pad": "x" * 600}
        with mock.patch.object(sync.urllib.request, "urlopen", side_effect=http_error(400, payload)):
            with self.assertRaises(sync.GiteeApiError) as ctx:
                self.client.get_repo("yyiln", "NEU-Better")
        text = str(ctx.exception)
        self.assertIn("HTTP 400", text)
        self.assertIn("target_commitish invalid", text)
        self.assertIn("access_token=***", text)
        self.assertNotIn(self.token, text)
        self.assertLessEqual(len(text), 560)

    def test_multipart_contains_token_filename_and_bytes(self):
        payload = b"\x00APK\xffBYTES\r\n"
        body, content_type = sync._multipart_body(
            {"access_token": self.token}, "file", "NEU-Better-0.5.4-android.apk", payload, "application/vnd.android.package-archive"
        )
        self.assertIn("multipart/form-data; boundary=", content_type)
        self.assertIn(b'name="access_token"', body)
        self.assertIn(self.token.encode("utf-8"), body)
        self.assertIn(b'name="file"; filename="NEU-Better-0.5.4-android.apk"', body)
        self.assertIn(payload, body)

        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "app.apk")
            with open(path, "wb") as handle:
                handle.write(payload)
            import subprocess as real_subprocess
            completed = real_subprocess.CompletedProcess(["curl"], 0, stdout='{"id": 7}\n201', stderr="")
            with mock.patch.object(sync.shutil, "which", return_value="/usr/bin/curl"):
                with mock.patch.object(sync.subprocess, "run", return_value=completed) as run_mock:
                    result = self.client.upload_attach_file("yyiln", "NEU-Better", 42, path)
            self.assertEqual(result, {"id": 7})
            cmd = run_mock.call_args.args[0]
            self.assertIn("--http1.1", cmd)
            self.assertIn("access_token=" + urllib.parse.quote_plus(self.token), cmd[-1])
            mime = mimetypes.guess_type(path)[0] or "application/octet-stream"
            self.assertIn("file=@{};type={}".format(path, mime), cmd)

            failed = real_subprocess.CompletedProcess(
                ["curl"], 0, stdout='{"message":"bad access_token=' + self.token + '"}\n400', stderr=""
            )
            with mock.patch.object(sync.shutil, "which", return_value="/usr/bin/curl"):
                with mock.patch.object(sync.subprocess, "run", return_value=failed):
                    with self.assertRaises(sync.GiteeApiError) as ctx:
                        self.client.upload_attach_file("yyiln", "NEU-Better", 42, path)
            self.assertEqual(ctx.exception.status, 400)
            self.assertNotIn(self.token, str(ctx.exception))

            with mock.patch.object(sync.shutil, "which", return_value=None):
                with mock.patch.object(self.client, "_request", return_value={"id": 8}) as req:
                    self.assertEqual(self.client.upload_attach_file("yyiln", "NEU-Better", 42, path), {"id": 8})
            self.assertEqual(req.call_args.kwargs["params"], {"access_token": self.token})
            self.assertEqual(req.call_args.kwargs["timeout"], 300)

    def test_network_error_message_includes_redacted_reason(self):
        with mock.patch.object(
            sync.urllib.request, "urlopen", side_effect=urllib.error.URLError("timed out access_token=" + self.token)
        ):
            with self.assertRaises(sync.GiteeApiError) as ctx:
                self.client.get_repo("yyiln", "NEU-Better")
        self.assertIn("timed out", str(ctx.exception))
        self.assertIn("access_token=***", str(ctx.exception))
        self.assertNotIn(self.token, str(ctx.exception))


class SyncFlowTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.apk = os.path.join(self.tmp.name, "NEU-Better-0.5.4-android.apk")
        self.sha = self.apk + ".sha256"
        for path, data in ((self.apk, b"apk-bytes"), (self.sha, b"abc  apk\n")):
            with open(path, "wb") as handle:
                handle.write(data)
        self.client = mock.MagicMock()
        self.client.get_default_branch.return_value = "master"

    def test_missing_release_is_created_and_uploaded(self):
        self.client.get_release_by_tag.return_value = None
        self.client.create_release.return_value = {"id": 100}
        self.client.list_attach_files.return_value = []

        sync.sync_release_to_gitee(
            self.client, "yyiln", "NEU-Better", "v0.5.4", [self.apk, self.sha], "deadbeef", log=lambda *_: None
        )
        self.client.get_default_branch.assert_not_called()
        self.client.create_release.assert_called_once_with("yyiln", "NEU-Better", "v0.5.4", "deadbeef", body="", name="v0.5.4")
        self.assertEqual(self.client.upload_attach_file.call_count, 2)
        self.client.delete_attach_file.assert_not_called()

    def test_existing_release_deletes_all_same_name_before_upload_and_keeps_others(self):
        events = []
        self.client.get_release_by_tag.return_value = {"id": 55}
        self.client.list_attach_files.return_value = [
            {"id": 1, "name": os.path.basename(self.apk)},
            {"id": 2, "name": "keep-me.zip"},
            {"id": 3, "name": os.path.basename(self.apk)},
        ]
        self.client.delete_attach_file.side_effect = lambda *args: events.append(("delete", args[3]))
        self.client.upload_attach_file.side_effect = lambda *args: events.append(("upload", os.path.basename(args[3])))

        sync.sync_release_to_gitee(
            self.client, "yyiln/NEU-Better", None, "v0.5.4", [self.apk], "", log=lambda *_: None
        )
        self.client.create_release.assert_not_called()
        self.client.get_default_branch.assert_called_once_with("yyiln", "NEU-Better")
        self.assertEqual(events[0], ("delete", 1))
        self.assertEqual(events[1], ("delete", 3))
        self.assertEqual(events[2], ("upload", os.path.basename(self.apk)))
        self.assertEqual(len(events), 3)

    def test_failed_upload_recovers_existing_attachment_of_matching_size(self):
        size = os.path.getsize(self.apk)
        self.client.get_release_by_tag.return_value = {"id": 55}
        self.client.list_attach_files.side_effect = [
            [],
            [{"id": 9, "name": os.path.basename(self.apk), "size": size}],
        ]
        self.client.upload_attach_file.side_effect = sync.GiteeApiError(None, "timeout", "Gitee upload timeout")

        sync.sync_release_to_gitee(
            self.client, "yyiln", "NEU-Better", "v0.5.4", [self.apk], "master", log=lambda *_: None
        )
        self.assertEqual(self.client.upload_attach_file.call_count, 1)
        self.client.delete_attach_file.assert_not_called()

    def test_invalid_repo_or_empty_file_rejected(self):
        with self.assertRaises(ValueError):
            sync.sync_release_to_gitee(self.client, "bad-owner", None, "v1", [self.apk], "x", log=lambda *_: None)
        empty = os.path.join(self.tmp.name, "empty.apk")
        open(empty, "wb").close()
        with self.assertRaises(ValueError):
            sync.sync_release_to_gitee(self.client, "a/b", None, "v1", [empty], "x", log=lambda *_: None)

    def test_verify_download_urls_failure_only_returns_false(self):
        logs = []
        with mock.patch.object(sync.urllib.request, "urlopen", side_effect=urllib.error.URLError("cdn timeout")):
            ok = sync.verify_download_urls("yyiln/NEU-Better", "v0.5.4", ["a.apk"], log=logs.append)
        self.assertFalse(ok)
        self.assertTrue(any("WARNING" in line for line in logs))


class CliTests(unittest.TestCase):
    def test_empty_token_skips_without_network(self):
        with mock.patch.dict(os.environ, {"GITEE_TOKEN": ""}, clear=False):
            with mock.patch.object(sync.urllib.request, "urlopen") as urlopen:
                rc = sync.main(["--tag", "v0.5.4", "whatever.apk"])
        self.assertEqual(rc, 0)
        urlopen.assert_not_called()

    def test_empty_or_missing_gitee_repo_skips(self):
        for value in ("", None):
            with self.subTest(value=value):
                with tempfile.TemporaryDirectory() as tmp:
                    mirrors = os.path.join(tmp, "mirrors.json")
                    data = {} if value is None else {"giteeRepo": value}
                    with open(mirrors, "w", encoding="utf-8") as handle:
                        json.dump(data, handle)
                    with mock.patch.dict(os.environ, {"GITEE_TOKEN": "tok"}, clear=False):
                        with mock.patch.object(sync.urllib.request, "urlopen") as urlopen:
                            rc = sync.main(["--tag", "v0.5.4", "--mirrors", mirrors, "whatever.apk"])
                    self.assertEqual(rc, 0)
                    urlopen.assert_not_called()

    def test_verify_failure_still_returns_zero(self):
        with tempfile.TemporaryDirectory() as tmp:
            apk = os.path.join(tmp, "NEU-Better-0.5.4-android.apk")
            with open(apk, "wb") as handle:
                handle.write(b"apk")
            with mock.patch.dict(os.environ, {"GITEE_TOKEN": "tok"}, clear=False):
                with mock.patch.object(sync, "GiteeClient", return_value=mock.MagicMock()):
                    with mock.patch.object(sync, "sync_release_to_gitee", return_value={"id": 1}):
                        with mock.patch.object(sync, "verify_download_urls", return_value=False) as verify:
                            rc = sync.main(["--tag", "v0.5.4", "--repo", "yyiln/NEU-Better", apk])
            self.assertEqual(rc, 0)
            verify.assert_called_once()


if __name__ == "__main__":
    unittest.main()
