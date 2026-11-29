import os
import re
import subprocess
import sys
import tempfile
import time
from pathlib import Path
from zipfile import ZipFile


def check_obs(archives, *, modern=False, legacy=False):
    with tempfile.TemporaryDirectory(prefix="fadersync-obs-") as directory:
        root = Path(directory)
        config = root / "config"
        data = root / "data"
        runtime = root / "run"
        runtime.mkdir(mode=0o700)
        legacy_root = config / "obs-studio/plugins"
        modern_root = data / "obs-studio/plugins"
        if legacy:
            with ZipFile(archives / "FaderSyncPlugin-linux-x64-obs32.zip") as package:
                package.extractall(legacy_root)
        if modern:
            with ZipFile(archives / "FaderSyncPlugin-linux-x64.zip") as package:
                package.extractall(modern_root)

        expected = (modern_root / "FaderSyncPlugin/FaderSyncPlugin.so" if modern else
                    legacy_root / "FaderSyncPlugin/bin/64bit/FaderSyncPlugin.so")
        for plugin_root in (legacy_root, modern_root):
            assert not (plugin_root / "FaderSyncPlugin/data").exists(), plugin_root
        env = dict(os.environ, XDG_CONFIG_HOME=str(config), XDG_DATA_HOME=str(data),
                   XDG_RUNTIME_DIR=str(runtime), QT_QPA_PLATFORM="xcb", LIBGL_ALWAYS_SOFTWARE="1")
        log_path = root / "obs.log"
        loading = f"[FaderSyncPlugin] <Plugin> Loading FaderSyncPlugin v{env['FADERSYNC_VERSION']}"
        with log_path.open("w") as log:
            obs = subprocess.Popen(["obs", "--verbose"], env=env, stdout=log, stderr=subprocess.STDOUT)
        try:
            deadline = time.monotonic() + 45
            while obs.poll() is None and time.monotonic() < deadline:
                output = log_path.read_text(errors="replace")
                if "==== Startup complete" in output:
                    break
                time.sleep(0.2)
            else:
                raise AssertionError(f"OBS frontend did not start (exit code {obs.poll()}).")

            maps = Path(f"/proc/{obs.pid}/maps").read_text().splitlines()
            modules = {line.split(maxsplit=5)[-1] for line in maps if line.endswith("/FaderSyncPlugin.so")}
            assert modules == {str(expected)}, modules
            assert output.count(loading) == 1, output
            assert "Tried to register obs_source_info" not in output, output
            assert re.search(r"(?m)^info: +FaderSyncPlugin\.so$", output)
            print(f"OBS frontend loaded {expected.relative_to(root)} (modern={modern}, legacy={legacy}).")
        finally:
            obs.terminate()
            try:
                obs.wait(timeout=5)
            except subprocess.TimeoutExpired:
                obs.kill()
                obs.wait()
            print(log_path.read_text(errors="replace"))


version, source = sys.argv[1:]
check_obs(Path(source), legacy=True)
if int(version.split(".", 1)[0]) >= 33:
    check_obs(Path(source), modern=True)
    check_obs(Path(source), modern=True, legacy=True)
