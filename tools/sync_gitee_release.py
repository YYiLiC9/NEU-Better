#!/usr/bin/env python3
"""Sync GitHub Release APK assets to a Gitee Release using only stdlib."""

import argparse
import json
import mimetypes
import os
import re
import shutil
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid

API_BASE = "https://gitee.com/api/v5"
DEFAULT_MIRRORS = os.path.join(
    os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "mirrors.json"
)


def _redact(text, token=""):
    value = str(text or "")
    if token:
        value = value.replace(token, "***")
        value = value.replace(urllib.parse.quote(token, safe=""), "***")
        value = value.replace(urllib.parse.quote_plus(token), "***")
    return re.sub(r"access_token=[^&\s]+", "access_token=***", value)


class GiteeApiError(Exception):
    """Gitee API error carrying HTTP status and response body (token-redacted)."""

    def __init__(self, status, body, message=None):
        self.status = status
        self.body = body
        detail = message or "Gitee API request failed"
        if status is not None:
            detail = "{} (HTTP {})".format(detail, status)
        super().__init__(detail)


def _multipart_body(fields, file_field, filename, content_bytes, content_type):
    """Build multipart/form-data body; returns (body_bytes, content_type_header)."""
    boundary = "----NeuBetterGitee" + uuid.uuid4().hex
    lines = []

    def add(value):
        lines.append(value.encode("utf-8") if isinstance(value, str) else value)

    for key, value in fields.items():
        add("--" + boundary + "\r\n")
        add('Content-Disposition: form-data; name="{}"\r\n\r\n'.format(key))
        add(str(value) + "\r\n")
    safe_filename = str(filename).replace('"', "%22").replace("\r", "").replace("\n", "")
    add("--" + boundary + "\r\n")
    add(
        'Content-Disposition: form-data; name="{}"; filename="{}"\r\n'.format(
            file_field, safe_filename
        )
    )
    add("Content-Type: {}\r\n\r\n".format(content_type or "application/octet-stream"))
    add(content_bytes)
    add("\r\n--" + boundary + "--\r\n")
    body = b"".join(lines)
    return body, "multipart/form-data; boundary=" + boundary


class GiteeClient:
    def __init__(self, token, api_base=API_BASE):
        self.token = token or ""
        self.api_base = api_base.rstrip("/")

    def _request(self, method, path, params=None, data=None, headers=None, timeout=30):
        method = method.upper()
        url = path if path.startswith("http://") or path.startswith("https://") else self.api_base + "/" + path.lstrip("/")
        query_params = dict(params or {})
        req_headers = dict(headers or {})
        body = None

        if method in ("GET", "DELETE", "HEAD"):
            if self.token:
                query_params["access_token"] = self.token
            if data is not None and not isinstance(data, bytes):
                query_params.update(data)
        else:
            if isinstance(data, (bytes, bytearray)):
                body = bytes(data)
                is_multipart = str(req_headers.get("Content-Type", "")).lower().startswith("multipart/")
                if self.token and not is_multipart and "access_token" not in query_params:
                    query_params["access_token"] = self.token
            else:
                form_fields = dict(query_params)
                form_fields.update(data or {})
                if self.token:
                    form_fields["access_token"] = self.token
                query_params = {}
                body = urllib.parse.urlencode(form_fields).encode("utf-8")
                req_headers.setdefault("Content-Type", "application/x-www-form-urlencoded")

        if query_params:
            url = url + ("&" if "?" in url else "?") + urllib.parse.urlencode(query_params)

        request = urllib.request.Request(url, data=body, headers=req_headers, method=method)
        try:
            with urllib.request.urlopen(request, timeout=timeout) as response:
                raw = response.read()
                status = getattr(response, "status", None) or response.getcode()
        except urllib.error.HTTPError as exc:
            try:
                raw_error = exc.read()
            except Exception:
                raw_error = b""
            response_body = _redact(raw_error.decode("utf-8", errors="replace"), self.token)
            snippet = response_body.strip()[:500]
            detail = "Gitee HTTP error: " + snippet if snippet else "Gitee HTTP error"
            raise GiteeApiError(exc.code, response_body, detail) from None
        except urllib.error.URLError as exc:
            reason = _redact(getattr(exc, "reason", exc), self.token)
            raise GiteeApiError(None, reason, "Gitee network error: {}".format(reason)) from None
        except OSError as exc:
            raise GiteeApiError(None, _redact(exc, self.token), "Gitee I/O error") from None

        if status is not None and not (200 <= status < 300):
            response_text = _redact(raw.decode("utf-8", errors="replace"), self.token)
            snippet = response_text.strip()[:500]
            detail = "Gitee HTTP error: " + snippet if snippet else "Gitee HTTP error"
            raise GiteeApiError(status, response_text, detail)

        if not raw:
            return {}
        try:
            return json.loads(raw.decode("utf-8"))
        except (ValueError, UnicodeDecodeError):
            raise GiteeApiError(status, "invalid JSON response", "Gitee returned non-JSON body") from None

    def get_repo(self, owner, repo):
        return self._request("GET", "repos/{}/{}".format(_seg(owner), _seg(repo)))

    def get_default_branch(self, owner, repo):
        try:
            info = self.get_repo(owner, repo)
            branch = info.get("default_branch") if isinstance(info, dict) else None
            return branch or "master"
        except Exception:
            return "master"

    def get_release_by_tag(self, owner, repo, tag):
        path = "repos/{}/{}/releases/tags/{}".format(_seg(owner), _seg(repo), _seg(tag))
        try:
            return self._request("GET", path)
        except GiteeApiError as exc:
            if exc.status == 404:
                return None
            raise

    def create_release(self, owner, repo, tag, target_commitish, body="", name=None):
        payload = {
            "tag_name": tag,
            "name": name or tag,
            "target_commitish": target_commitish,
            "body": body or name or tag or "release",
            "prerelease": "false",
        }
        return self._request("POST", "repos/{}/{}/releases".format(_seg(owner), _seg(repo)), data=payload)

    def list_attach_files(self, owner, repo, release_id):
        path = "repos/{}/{}/releases/{}/attach_files".format(_seg(owner), _seg(repo), _seg(release_id))
        result = self._request("GET", path)
        return result if isinstance(result, list) else []

    def delete_attach_file(self, owner, repo, release_id, attach_id):
        path = "repos/{}/{}/releases/{}/attach_files/{}".format(
            _seg(owner), _seg(repo), _seg(release_id), _seg(attach_id)
        )
        return self._request("DELETE", path)

    def upload_attach_file(self, owner, repo, release_id, file_path):
        filename = os.path.basename(file_path)
        content_type = mimetypes.guess_type(filename)[0] or "application/octet-stream"
        path = "repos/{}/{}/releases/{}/attach_files".format(_seg(owner), _seg(repo), _seg(release_id))

        curl_bin = shutil.which("curl")
        if curl_bin:
            url = "{}/{}?{}".format(
                self.api_base, path, urllib.parse.urlencode({"access_token": self.token})
            )
            cmd = [
                curl_bin,
                "--http1.1",
                "--silent",
                "--show-error",
                "--connect-timeout", "15",
                "--max-time", "300",
                "--speed-limit", "10240",
                "--speed-time", "45",
                "--write-out", "\n%{http_code}",
                "-X", "POST",
                "-F", "file=@{};type={}".format(file_path, content_type),
                url,
            ]
            completed = subprocess.run(
                cmd,
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="replace",
                timeout=360,
            )
            raw_out = completed.stdout or ""
            body_text, _, code_text = raw_out.rpartition("\n")
            try:
                status = int(code_text.strip())
            except ValueError:
                status = 0
            clean_body = _redact(body_text, self.token).strip()
            if completed.returncode != 0:
                err = _redact((completed.stderr or "").strip()[-300:], self.token)
                detail = "Gitee upload network error (curl exit {}): {}".format(
                    completed.returncode, err or "unknown"
                )
                raise GiteeApiError(None, err, detail)
            if status < 200 or status >= 300:
                snippet = clean_body[:500]
                detail = "Gitee HTTP error: " + snippet if snippet else "Gitee HTTP error"
                raise GiteeApiError(status or None, clean_body, detail)
            if not clean_body:
                return {}
            try:
                return json.loads(clean_body)
            except ValueError:
                raise GiteeApiError(status, "invalid JSON response", "Gitee returned non-JSON body") from None

        with open(file_path, "rb") as handle:
            content = handle.read()
        body, header = _multipart_body(
            {"access_token": self.token}, "file", filename, content, content_type
        )
        return self._request(
            "POST",
            path,
            params={"access_token": self.token},
            data=body,
            headers={"Content-Type": header},
            timeout=300,
        )


def _seg(value):
    value = str(value or "")
    if not value or "/" in value or value in (".", ".."):
        raise ValueError("Invalid path segment: {!r}".format(value))
    return urllib.parse.quote(value, safe="")


def _split_repo(owner_or_repo, repo=None):
    if repo is None or repo == "":
        parts = str(owner_or_repo or "").strip().split("/")
        if len(parts) != 2 or not parts[0] or not parts[1]:
            raise ValueError("Gitee repo must be in 'owner/repo' format")
        owner, name = parts
    else:
        owner, name = str(owner_or_repo).strip(), str(repo).strip()
    if (
        not owner
        or not name
        or "/" in owner
        or "/" in name
        or any(ch.isspace() for ch in owner + name)
    ):
        raise ValueError("Gitee repo must be in 'owner/repo' format")
    return owner, name


def sync_release_to_gitee(client, owner, repo, tag, files, target_commitish, log=print):
    owner, repo_name = _split_repo(owner, repo)
    full_repo = "{}/{}".format(owner, repo_name)
    local_files = list(files or [])
    if not local_files:
        raise ValueError("At least one local file is required")
    for file_path in local_files:
        if not os.path.isfile(file_path):
            raise ValueError("Local file does not exist: {}".format(file_path))
        if os.path.getsize(file_path) <= 0:
            raise ValueError("Local file is empty: {}".format(file_path))

    commitish = target_commitish or client.get_default_branch(owner, repo_name) or "master"
    release = client.get_release_by_tag(owner, repo_name, tag)
    if release is None:
        log("Creating Gitee release {} on {}/{}...".format(tag, owner, repo_name))
        release = client.create_release(owner, repo_name, tag, commitish, body="", name=tag)
    else:
        log("Reusing existing Gitee release {} (id={}).".format(tag, release.get("id")))

    release_id = release.get("id") if isinstance(release, dict) else None
    if release_id is None:
        raise GiteeApiError(None, "missing release id", "Gitee release response missing id")

    filenames = []
    for file_path in local_files:
        filename = os.path.basename(file_path)
        filenames.append(filename)
        attachments = client.list_attach_files(owner, repo_name, release_id)
        same_name = [a for a in attachments if a.get("name") == filename]
        for old in same_name:
            log("Deleting existing attachment {} (id={}).".format(filename, old.get("id")))
            client.delete_attach_file(owner, repo_name, release_id, old.get("id"))
        log("Uploading {}...".format(filename))
        expected_size = os.path.getsize(file_path)
        token_text = client.token if isinstance(getattr(client, "token", None), str) else ""
        max_attempts = 3
        for attempt in range(1, max_attempts + 1):
            try:
                client.upload_attach_file(owner, repo_name, release_id, file_path)
                break
            except GiteeApiError as exc:
                attachments_after = client.list_attach_files(owner, repo_name, release_id)
                recovered = None
                for item in attachments_after:
                    if item.get("name") != filename:
                        continue
                    remote_size = item.get("size")
                    if remote_size is None or int(remote_size) == expected_size:
                        recovered = item
                        break
                if recovered is not None:
                    log("Recovered completed upload for {} (id={}).".format(filename, recovered.get("id")))
                    break
                if attempt >= max_attempts:
                    raise
                log(
                    "Upload attempt {}/{} failed for {}: {}; retrying...".format(
                        attempt, max_attempts, filename, _redact(exc, token_text)
                    )
                )
                for item in attachments_after:
                    if item.get("name") == filename:
                        client.delete_attach_file(owner, repo_name, release_id, item.get("id"))
                time.sleep(5 * attempt)

    log("Uploaded {} attachment(s) to {}/{} release {}.".format(len(filenames), owner, repo_name, tag))
    return release


def verify_download_urls(repo, tag, filenames, timeout=20, log=print):
    """HEAD-check public download URLs; CDN/network failures only warn, never fail CI."""
    owner, repo_name = _split_repo(repo)
    full_repo = "{}/{}".format(owner, repo_name)
    all_ok = True
    for filename in filenames:
        url = "https://gitee.com/{}/releases/download/{}/{}".format(
            full_repo, urllib.parse.quote(str(tag), safe=""), urllib.parse.quote(filename, safe="")
        )
        request = urllib.request.Request(url, method="HEAD")
        try:
            with urllib.request.urlopen(request, timeout=timeout) as response:
                status = getattr(response, "status", None) or response.getcode()
            if status < 200 or status >= 400:
                all_ok = False
                log("WARNING: Gitee download check returned HTTP {} for {}".format(status, filename))
        except Exception as exc:
            all_ok = False
            log("WARNING: Gitee download check failed for {}: {}".format(filename, exc))
    return all_ok


def main(argv=None):
    parser = argparse.ArgumentParser(description="Upload GitHub Release files to a Gitee Release.")
    parser.add_argument("--tag", required=True, help="Gitee Release tag (e.g. v0.5.4)")
    parser.add_argument("--repo", default=None, help="Gitee owner/repo (default: giteeRepo in --mirrors)")
    parser.add_argument("--mirrors", default=DEFAULT_MIRRORS, help="Path to mirrors.json")
    parser.add_argument("--commitish", default="", help="Target branch or commit sha for a new release")
    parser.add_argument("--skip-verify", action="store_true", help="Skip post-upload HEAD smoke checks")
    parser.add_argument("files", nargs="+", help="Local files to upload")
    args = parser.parse_args(argv)

    token = (os.environ.get("GITEE_TOKEN") or "").strip()
    if not token:
        print("WARNING: GITEE_TOKEN is not set; skipping Gitee release sync.")
        return 0

    repo_value = args.repo
    if repo_value is None:
        try:
            with open(args.mirrors, "r", encoding="utf-8") as handle:
                mirrors = json.load(handle)
            repo_value = mirrors.get("giteeRepo") if isinstance(mirrors, dict) else ""
        except (OSError, ValueError) as exc:
            print("WARNING: cannot read giteeRepo from {} ({}); skipping Gitee release sync.".format(args.mirrors, exc))
            return 0

    if not repo_value or not str(repo_value).strip():
        print("WARNING: giteeRepo is empty or not configured; skipping Gitee release sync.")
        return 0

    try:
        owner, repo_name = _split_repo(str(repo_value).strip())
    except ValueError as exc:
        print("ERROR: {}".format(exc))
        return 2

    client = GiteeClient(token)
    try:
        sync_release_to_gitee(client, owner, repo_name, args.tag, args.files, args.commitish)
    except (GiteeApiError, ValueError, OSError) as exc:
        print("ERROR: Gitee release sync failed: {}".format(_redact(exc, token)), file=sys.stderr)
        return 1

    if not args.skip_verify:
        verify_download_urls("{}/{}".format(owner, repo_name), args.tag, [os.path.basename(p) for p in args.files])
    return 0


if __name__ == "__main__":
    sys.exit(main())
