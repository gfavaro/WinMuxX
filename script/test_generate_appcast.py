"""Exercise appcast generation against the release validator."""

import importlib.util
import tempfile
import unittest
from pathlib import Path


def load(name, filename):
    spec = importlib.util.spec_from_file_location(name, Path(__file__).with_name(filename))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


generator = load("generate_appcast", "generate_appcast.py")
validator = load("validate_appcast", "validate-appcast.py")

URL = "https://github.com/gfavaro/WinMuxX/releases/download/gf-v0.7.0/WinMuxX-0.7.0-42.zip"


class GenerateAppcastTest(unittest.TestCase):
    def test_generated_feed_validates(self):
        with tempfile.TemporaryDirectory() as directory:
            feed = Path(directory) / "appcast.xml"
            feed.write_text(generator.generate_appcast(
                "42", "0.7.0", URL, 12345, "test-signature",
                "https://github.com/gfavaro/WinMuxX/releases/tag/gf-v0.7.0"))
            validator.validate_appcast(feed, "42", "0.7.0", URL)
            text = feed.read_text()
            self.assertIn('sparkle:version="42"', text)
            self.assertIn('sparkle:edSignature="test-signature"', text)
            self.assertIn("gf-v0.7.0", text)

    def test_stale_build_is_rejected(self):
        with tempfile.TemporaryDirectory() as directory:
            feed = Path(directory) / "appcast.xml"
            feed.write_text(generator.generate_appcast("41", "0.7.0", URL, 1, "sig"))
            with self.assertRaisesRegex(ValueError, "version"):
                validator.validate_appcast(feed, "42", "0.7.0", URL)


if __name__ == "__main__":
    unittest.main()
