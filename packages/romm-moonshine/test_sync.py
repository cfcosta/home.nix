import json
import re
import shlex
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import sync

JPEG = b"\xff\xd8\xff\xe0cover"


class FakeRomm:
    def __init__(self, roms):
        self.items = roms
        self.downloads = 0

    def roms(self, platform):
        return [rom for rom in self.items if rom["platform_fs_slug"] == platform]

    def get(self, path):
        self.downloads += 1
        return JPEG


class ExportTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name) / "roms"
        self.ps3 = self.root / "ps3"
        self.ps3.mkdir(parents=True)
        self.output = Path(self.temp.name) / "export"

    def entries(self):
        return sorted((self.output / "current").glob("*.desktop"))

    def ps3_game(self, name="Dragon's Crown", ident=2, nested=False, folder=None):
        location = self.ps3 / (folder or name) if nested else self.ps3
        location.mkdir(exist_ok=True)
        iso = location / f"{name}.iso"
        iso.touch()
        return {
            "id": ident,
            "name": name,
            "fs_name": location.name if nested else iso.name,
            "platform_fs_slug": "ps3",
            "path_cover_large": f"/assets/{ident}/big.png?ts=1",
        }, iso

    def test_ps3_nested_iso_ignores_update_packages(self):
        rom, iso = self.ps3_game(nested=True)
        updates = iso.parent / "update"
        updates.mkdir()
        (updates / "patch.pkg").touch()
        self.assertEqual(sync.local_game(rom, self.root), iso)
        iso.unlink()
        self.assertIsNone(sync.local_game(rom, self.root))

    def test_ps3_extracted_disc_and_ambiguous_dumps(self):
        rom, iso = self.ps3_game(nested=True)
        disc = iso.parent / "disc"
        boot = disc / "PS3_GAME/USRDIR/EBOOT.BIN"
        boot.parent.mkdir(parents=True)
        boot.touch()
        (disc / "PS3_GAME/PARAM.SFO").touch()
        self.assertIsNone(sync.local_game(rom, self.root))
        iso.unlink()
        self.assertEqual(sync.local_game(rom, self.root), disc)
        boot.unlink()
        self.assertIsNone(sync.local_game(rom, self.root))

    def test_ps3_escaping_paths_and_installer_are_not_launched(self):
        rom, iso = self.ps3_game()
        for name in ("../outside.iso", "/etc", str(iso), "install.pkg"):
            with self.subTest(name=name):
                self.assertIsNone(sync.local_game({**rom, "fs_name": name}, self.root))
        outside = Path(self.temp.name) / "outside.iso"
        outside.touch()
        iso.unlink()
        iso.symlink_to(outside)
        self.assertIsNone(sync.local_game(rom, self.root))

    def test_launches_game_with_cover_fullscreen_and_stream_audio(self):
        rom, iso = self.ps3_game("Tales of Vesperia: 100% Edition")
        api = FakeRomm([rom])
        self.assertEqual(sync.refresh(api, self.root, self.output), 1)
        entry = self.entries()[0].read_text()
        self.assertIn("Name=Tales of Vesperia: 100% Edition (PS3)", entry)
        # The desktop scanner unescapes values, splits Exec, then expands %%.
        raw = next(line[5:] for line in entry.splitlines() if line.startswith("Exec="))
        decoded = re.sub(
            r"\\(.)",
            lambda m: {"n": "\n", "r": "\r", "t": "\t", "s": " "}.get(m[1], m[1]),
            raw,
        )
        argv = [arg.replace("%%", "%") for arg in shlex.split(decoded)]
        self.assertEqual(
            argv,
            [
                "/run/current-system/sw/bin/env",
                "SDL_AUDIODRIVER=pulseaudio",
                "SDL_AUDIO_DRIVER=pulseaudio",
                "/run/current-system/sw/bin/rpcs3",
                "--no-gui",
                "--fullscreen",
                str(iso),
            ],
        )
        icon = Path(
            next(line[5:] for line in entry.splitlines() if line.startswith("Icon="))
        )
        self.assertEqual(icon.suffix, ".jpg")  # RomM calls JPEGs big.png.
        self.assertEqual(icon.read_bytes(), JPEG)
        sync.refresh(api, self.root, self.output)
        self.assertEqual(api.downloads, 1)

    def test_failure_preserves_previous_listing_and_covers(self):
        rom, _ = self.ps3_game()
        api = FakeRomm([rom])
        sync.refresh(api, self.root, self.output)
        old = (self.output / "current").resolve()
        newer, _ = self.ps3_game("New game", 3)
        api.items.append(newer)
        with (
            patch.object(api, "get", side_effect=OSError("offline")),
            self.assertRaises(OSError),
        ):
            sync.refresh(api, self.root, self.output)
        self.assertEqual((self.output / "current").resolve(), old)
        self.assertEqual(len(self.entries()), 1)
        self.assertTrue(old.is_dir())

    def test_success_removes_stale_entries_but_keeps_old_cover_paths(self):
        rom, _ = self.ps3_game()
        sync.refresh(FakeRomm([rom]), self.root, self.output)
        old_entry = self.entries()[0].read_text()
        previous = (self.output / "current").resolve()
        old_icon = Path(
            next(
                line[5:] for line in old_entry.splitlines() if line.startswith("Icon=")
            )
        )
        sync.refresh(FakeRomm([]), self.root, self.output)
        self.assertEqual(self.entries(), [])
        self.assertTrue(old_icon.exists())
        self.assertTrue(previous.is_dir())

    def test_missing_mount_does_not_erase_cache(self):
        rom, iso = self.ps3_game()
        sync.refresh(FakeRomm([rom]), self.root, self.output)
        iso.unlink()
        self.ps3.rmdir()
        with self.assertRaises(OSError):
            sync.refresh(FakeRomm([rom]), self.root, self.output)
        self.assertEqual(len(self.entries()), 1)

    def test_duplicate_titles_remain_distinct(self):
        first, _ = self.ps3_game("Game", 2, nested=True, folder="Game A")
        second, _ = self.ps3_game("Game", 3, nested=True, folder="Game B")
        sync.refresh(FakeRomm([first, second]), self.root, self.output)
        names = [
            next(
                line for line in p.read_text().splitlines() if line.startswith("Name=")
            )
            for p in self.entries()
        ]
        self.assertEqual(len(set(names)), 2)


class ApiTests(unittest.TestCase):
    def test_pagination(self):
        api = sync.Romm("https://romm.example", "secret")
        with patch.object(
            api,
            "get",
            side_effect=[
                json.dumps([{"id": 21, "fs_slug": "ps3"}]).encode(),
                json.dumps({"items": [{"id": 1}], "total": 2}).encode(),
                json.dumps({"items": [{"id": 2}], "total": 2}).encode(),
            ],
        ) as get:
            self.assertEqual([r["id"] for r in api.roms("ps3")], [1, 2])
            self.assertIn("offset=1", get.call_args.args[0])

    def test_incomplete_page_is_failure(self):
        api = sync.Romm("https://romm.example", "secret")
        with (
            patch.object(
                api,
                "get",
                side_effect=[
                    b'[{"id":21,"fs_slug":"ps3"}]',
                    b'{"items":[],"total":1}',
                ],
            ),
            self.assertRaises(ValueError),
        ):
            api.roms("ps3")

    def test_missing_platform_is_failure(self):
        api = sync.Romm("https://romm.example", "secret")
        with (
            patch.object(api, "get", return_value=b"[]"),
            self.assertRaises(ValueError),
        ):
            api.roms("ps3")

    def test_selects_ps3_platform_id_for_requests(self):
        api = sync.Romm("https://romm.example", "secret")
        with patch.object(
            api,
            "get",
            side_effect=[
                b'[{"id":21,"fs_slug":"psx"},{"id":29,"fs_slug":"ps3"}]',
                b'{"items":[{"id":2}],"total":1}',
            ],
        ) as get:
            self.assertEqual(api.roms("ps3"), [{"id": 2}])
            self.assertIn("platform_ids=29", get.call_args.args[0])

    def test_cross_origin_requests_and_redirects_are_rejected(self):
        api = sync.Romm("https://romm.example", "secret")
        with self.assertRaises(ValueError):
            api.get("https://other.example/cover.png")
        self.assertIsNone(
            sync.NoRedirect().redirect_request(
                None, None, 302, "Found", {}, "https://other.example"
            )
        )


if __name__ == "__main__":
    unittest.main()
