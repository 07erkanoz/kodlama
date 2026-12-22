#!/usr/bin/env python3
"""Bellek bitince: köprü kapatılırsa servis onu geri açar, ajanların süreçleri köprüden önce seçilir.
Ayrı HOME; systemctl ve cgroup sahtedir. Kullanım: python kopru/test/bellek_test.py"""
from __future__ import annotations

import importlib.util
import os
import subprocess
import sys
import tempfile
from pathlib import Path

G = Path(tempfile.mkdtemp(prefix="atolye-bellek-"))
os.environ.update(ATOLYE_EV=str(G / "ev"), ATOLYE_KOK=str(G / "kok"), HOME=str(G), ATOLYE_KIMLIK_YOK="1",
                  XDG_CONFIG_HOME=str(G / ".config"), PATH=f"{G}/bin:{os.environ['PATH']}")
(G / "ev").mkdir()
(G / "bin").mkdir()
s = importlib.util.spec_from_file_location("kopru", Path(__file__).resolve().parents[1] / "atolye_kopru.py")
k = importlib.util.module_from_spec(s)
s.loader.exec_module(k)

BIRIM = G / ".config/systemd/user/atolye-kopru.service"
EK = BIRIM.with_name("atolye-kopru.service.d") / "50-yeniden-ac.conf"


def servis(yeniden: str, yer: Path):
    f = G / "bin/systemctl"
    f.write_text(f'#!/bin/sh\necho "$@" >> {G}/cagrilar\ncase "$*" in *show*) echo Restart={yeniden}; '
                 f'echo FragmentPath={yer};; esac\n')
    f.chmod(0o755)
    (G / "cagrilar").write_text("")


def yeniden_acilir():
    servis("always", BIRIM)
    k.hep_yeniden_acilsin()
    assert not EK.exists(), "zaten açılıyor: dokunulmaz"
    servis("on-failure", Path("/usr/lib/systemd/user/atolye-kopru.service"))
    k.hep_yeniden_acilsin()
    assert not EK.exists(), "başkasının servisi: dokunulmaz"
    servis("on-failure", BIRIM)
    k.hep_yeniden_acilsin()
    assert "Restart=always" in EK.read_text() and "RestartPreventExitStatus=4" in EK.read_text()
    assert "--user daemon-reload" in (G / "cagrilar").read_text()
    assert "'Restart=always'" in k.UZAK_KOPRU_KURULUM and "OOMScoreAdjust=300" not in k.UZAK_KOPRU_KURULUM
    print("✓ eski kurulumun servisi de hep yeniden açılır")


def ajanlar_once():
    if not sys.platform.startswith("linux"):
        return
    p = subprocess.Popen(["sleep", "30"])
    try:
        cg = G / "cg/kopru"
        cg.mkdir(parents=True)
        (cg / "cgroup.procs").write_text(f"{os.getpid()}\n{p.pid}\n999999999\n")
        k.CGROUP_KOKU, k._cgroup = G / "cg", lambda pid: "/kopru"
        once = Path("/proc/self/oom_score_adj").read_text()
        k.ajanlari_one_al()
        assert int(Path(f"/proc/{p.pid}/oom_score_adj").read_text()) >= k.KOPRU_OOM
        assert Path("/proc/self/oom_score_adj").read_text() == once, "köprünün kendisi öne alınmaz"
    finally:
        p.kill()
        p.wait()
    print("✓ bellek biterse önce ajanların süreçleri")


yeniden_acilir()
ajanlar_once()
print("tamam")
