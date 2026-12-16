"""Uploads models, images and sounds to Roblox through Open Cloud. Standard library only.

    python cli/rbx_upload.py chair.fbx --user-id 123
    python cli/rbx_upload.py door.wav --name "Door slam" --group-id 456
    python cli/rbx_upload.py chair.fbx --update 789      (new version of an asset you own)

The API key is read from the ROBLOX_API_KEY environment variable and is never printed or accepted as an argument.
Create one at https://create.roblox.com/dashboard/credentials with the Assets API, read and write.
"""
import argparse
import json
import os
import sys
import time
import urllib.error
import urllib.request
import uuid
from pathlib import Path

API = "https://apis.roblox.com/assets/v1"
TYPES = {
    ".fbx": ("Model", "model/fbx"),
    ".png": ("Decal", "image/png"),
    ".jpg": ("Decal", "image/jpeg"),
    ".jpeg": ("Decal", "image/jpeg"),
    ".wav": ("Audio", "audio/wav"),
    ".mp3": ("Audio", "audio/mpeg"),
    ".ogg": ("Audio", "audio/ogg"),
    ".flac": ("Audio", "audio/flac"),
}


class UploadError(Exception):
    pass


def make_request(path, name=None, description="", user_id=None, group_id=None, update=None):
    """Returns (HTTP method, URL path, request details, content type)."""
    path = Path(path)
    if path.suffix.lower() not in TYPES:
        raise UploadError(f"Can't upload {path.suffix or 'a file with no extension'}. Use: {', '.join(TYPES)}")
    asset_type, content_type = TYPES[path.suffix.lower()]
    if update:
        if asset_type != "Model":
            raise UploadError("Only models can be updated. Upload images and sounds as new assets.")
        return "PATCH", f"/assets/{update}", {"assetId": str(update)}, content_type
    if bool(user_id) == bool(group_id):
        raise UploadError("Give exactly one of --user-id or --group-id.")
    creator = {"userId": str(user_id)} if user_id else {"groupId": str(group_id)}
    details = {
        "assetType": asset_type,
        "displayName": name or path.stem,
        "description": description,
        "creationContext": {"creator": creator},
    }
    return "POST", "/assets", details, content_type


def encode_form(details, data, content_type):
    boundary = uuid.uuid4().hex
    body = b"".join([
        f"--{boundary}\r\nContent-Disposition: form-data; name=\"request\"\r\n"
        f"Content-Type: application/json\r\n\r\n{json.dumps(details)}\r\n".encode(),
        # A fixed file name, so nothing about the local file leaves the computer.
        f"--{boundary}\r\nContent-Disposition: form-data; name=\"fileContent\"; filename=\"asset\"\r\n"
        f"Content-Type: {content_type}\r\n\r\n".encode(),
        data,
        f"\r\n--{boundary}--\r\n".encode(),
    ])
    return body, f"multipart/form-data; boundary={boundary}"


def _call(method, url, key, body=None, content_type=None):
    headers = {"x-api-key": key}
    if content_type:
        headers["Content-Type"] = content_type
    request = urllib.request.Request(url, data=body, method=method, headers=headers)
    try:
        with urllib.request.urlopen(request, timeout=60) as response:
            return json.load(response)
    except urllib.error.HTTPError as error:
        with error:
            text = error.read().decode("utf-8", "replace")[:500]
        raise UploadError(f"Roblox answered {error.code}: {text}") from None
    except urllib.error.URLError as error:
        raise UploadError(f"Could not reach Roblox: {error.reason}") from None


def upload(path, key, api=API, wait=2.0, tries=60, **options):
    """Uploads a file and waits for Roblox to process it. Returns the finished asset as a dict."""
    method, route, details, content_type = make_request(path, **options)
    body, form_type = encode_form(details, Path(path).read_bytes(), content_type)
    operation = _call(method, api + route, key, body, form_type)
    operation_id = operation.get("operationId")
    if not operation_id:
        raise UploadError(f"Unexpected answer from Roblox: {operation}")
    for _ in range(tries):
        if operation.get("done"):
            if operation.get("error"):
                raise UploadError(f"Roblox rejected the file: {operation['error'].get('message', operation['error'])}")
            return operation["response"]
        time.sleep(wait)
        operation = _call("GET", f"{api}/operations/{operation_id}", key)
    raise UploadError("Timed out waiting for Roblox. The upload may still finish; check your inventory.")


def main(argv=None):
    parser = argparse.ArgumentParser(description="Upload a model, image or sound to Roblox.")
    parser.add_argument("file", type=Path)
    parser.add_argument("--name", help="display name (default: the file name)")
    parser.add_argument("--description", default="")
    parser.add_argument("--user-id")
    parser.add_argument("--group-id")
    parser.add_argument("--update", metavar="ASSET_ID", help="upload a new version of this model")
    parser.add_argument("--dry-run", action="store_true", help="show what would be sent, without sending it")
    args = parser.parse_args(argv)
    options = dict(name=args.name, description=args.description, user_id=args.user_id,
                   group_id=args.group_id, update=args.update)
    try:
        if not args.file.is_file():
            raise UploadError(f"No such file: {args.file}")
        if args.dry_run:
            method, route, details, _ = make_request(args.file, **options)
            print(f"{method} {API}{route}\n{json.dumps(details, indent=2)}")
            return 0
        key = os.environ.get("ROBLOX_API_KEY")
        if not key:
            raise UploadError("Set the ROBLOX_API_KEY environment variable first.")
        asset = upload(args.file, key, **options)
    except UploadError as error:
        print(f"Error: {error}", file=sys.stderr)
        return 1
    print(f"Asset ID: {asset['assetId']}")
    state = asset.get("moderationResult", {}).get("moderationState")
    if state:
        print(f"Moderation: {state}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
