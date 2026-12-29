"""Keep the security review's storage/migration advice aligned with the key source."""
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]


class ClipboardKeyDocumentation(unittest.TestCase):
    def test_review_names_actual_file_location_and_migration(self):
        source = (ROOT / "AOMCore/Services/ClipboardArchiveEncryption.swift").read_text()
        review = (ROOT / "docs/security-review-7.29.md").read_text()
        folder = re.search(r'AOMSupportDirectory\.resolve\("([^"]+)"', source)[1]
        leaf = re.search(r'\.appendingPathComponent\("([^"]+)", isDirectory: false\)', source)[1]
        self.assertIn("Application Support/AllOfMacOS/" + folder, review)
        self.assertIn(leaf, review)
        self.assertIn("0600", review)
        self.assertIn("0700", review)
        self.assertIn("Keychain item can be migrated", review)
        self.assertNotIn("AES-GCM with a keychain key", review.lower().replace("aes-gcm", "AES-GCM"))


if __name__ == "__main__":
    unittest.main()
