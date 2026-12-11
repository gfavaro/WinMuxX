#!/usr/bin/env python3
"""Generate the single-item Sparkle appcast for a published release."""

import argparse
import email.utils
import xml.etree.ElementTree as ET
from xml.sax.saxutils import escape

SPARKLE = "http://www.andymatuschak.org/xml-namespaces/sparkle"


def generate_appcast(build, short_version, archive_url, length, signature, notes_url=""):
    notes = f"<sparkle:releaseNotesLink>{escape(notes_url)}</sparkle:releaseNotesLink>" if notes_url else ""
    return f"""<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="{SPARKLE}">
  <channel>
    <title>WinMuxX</title>
    <link>https://gfavaro.github.io/WinMuxX/appcast.xml</link>
    <description>WinMuxX update feed</description>
    <language>en</language>
    <item>
      <title>Version {escape(short_version)}</title>
      {notes}
      <pubDate>{email.utils.formatdate(usegmt=True)}</pubDate>
      <enclosure url="{escape(archive_url, {'"': '&quot;'})}" type="application/octet-stream" sparkle:edSignature="{escape(signature, {'"': '&quot;'})}" length="{int(length)}" sparkle:version="{escape(str(build))}" sparkle:shortVersionString="{escape(short_version)}"/>
      <sparkle:version>{escape(str(build))}</sparkle:version>
      <sparkle:shortVersionString>{escape(short_version)}</sparkle:shortVersionString>
    </item>
  </channel>
</rss>
"""


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--build", required=True, help="Sparkle version (CFBundleVersion, integer build number)")
    parser.add_argument("--short-version", required=True, help="Marketing version (CFBundleShortVersionString)")
    parser.add_argument("--url", required=True, help="Release archive URL")
    parser.add_argument("--length", required=True, type=int, help="Archive size in bytes")
    parser.add_argument("--signature", required=True, help="Ed25519 signature from sign_update")
    parser.add_argument("--notes-url", default="", help="Release notes URL")
    parser.add_argument("--output", required=True, help="Appcast output path")
    args = parser.parse_args()
    text = generate_appcast(args.build, args.short_version, args.url, args.length, args.signature, args.notes_url)
    # Round-trip parse so a malformed feed never reaches the site.
    ET.fromstring(text)
    with open(args.output, "w", encoding="utf-8") as stream:
        stream.write(text)


if __name__ == "__main__":
    main()
