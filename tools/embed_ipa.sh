#!/bin/sh
# Usage: tools/embed_ipa.sh <encrypted.ipa>
# Stages Payload/<App>.app as EmbeddedPayload/<App> (suffix dropped so the
# signer seals it as resources), removes Watch/, replicates the main SINF
# to every SinfReplicationPaths entry from SC_Info/Manifest.plist.
set -eu
IPA="$1"
rm -rf EmbeddedPayload .embed_tmp
mkdir -p .embed_tmp
unzip -q "$IPA" -d .embed_tmp
APP=$(ls -d .embed_tmp/Payload/*.app | head -1)
NAME=$(basename "$APP" .app)
mkdir -p EmbeddedPayload
cp -R "$APP" "EmbeddedPayload/$NAME"
rm -rf "EmbeddedPayload/$NAME/Watch"
python3 - "$NAME" <<'PY'
import plistlib, shutil, sys, os
name = sys.argv[1]
root = os.path.join("EmbeddedPayload", name)
manifest = os.path.join(root, "SC_Info", "Manifest.plist")
if os.path.exists(manifest):
    with open(manifest, "rb") as f:
        data = plistlib.load(f)
    sinf_paths = data.get("SinfPaths") or []
    repl = data.get("SinfReplicationPaths") or []
    if sinf_paths:
        src = os.path.join(root, sinf_paths[0])
        for rel in repl:
            dst = os.path.join(root, rel)
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            if os.path.abspath(src) != os.path.abspath(dst):
                shutil.copyfile(src, dst)
        print(f"SINF replicated to {len(repl)} path(s)")
print(f"embedded: EmbeddedPayload/{name}")
PY
rm -rf .embed_tmp
