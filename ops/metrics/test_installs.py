import os, sys, unittest
sys.path.insert(0, os.path.dirname(__file__))
import installs


def row(n, date, path, country):
    return {"count": n, "dimensions": {"date": date, "clientRequestPath": path, "clientCountryName": country}}


class SummarizeTest(unittest.TestCase):
    def test_counts_zips_and_install_script_separately(self):
        s = installs.summarize([
            row(10, "2026-12-14", "/Markdown-Editor-0.9.0.zip", "JP"),
            row(20, "2026-12-29", "/Markdown-Editor-0.11.0.zip", "US"),
            row(5, "2026-12-29", "/install.sh", "US"),
            row(7, "2026-12-29", "/", "US"),
        ])
        self.assertEqual(s["zip"], 30)
        self.assertEqual(s["install_sh"], 5)
        self.assertEqual(s["zip_by_country"], {"JP": 10, "US": 20})
        self.assertEqual(s["zip_by_day"], {"2026-12-14": 10, "2026-12-29": 20})

    def test_empty(self):
        self.assertEqual(installs.summarize([])["zip"], 0)


if __name__ == "__main__":
    unittest.main()
