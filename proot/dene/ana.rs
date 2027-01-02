//! Hızlı yolun yanıtları ile çekirdeğinkileri karşılaştırır, bkz. dene.sh.
mod inside;
mod record;
mod shared;
mod msm {
    use crate::shared::Thread;
    pub unsafe fn answer(_: u64, _: u64, _: u64, _: &Thread, _: u64, _: u32) -> i64 { unreachable!() }
    pub unsafe fn map(_: u64, _: u64, _: u64, _: u64, _: u64) -> Option<i64> { None }
}
use shared::*;
use std::{arch::asm, collections::BTreeMap, ffi::{c_char, c_int, c_void, CStr, CString}, fs, os::unix::fs::{MetadataExt, PermissionsExt, symlink}};

extern "C" { fn mmap(a: *mut c_void, l: usize, p: c_int, f: c_int, d: c_int, o: i64) -> *mut c_void; }

unsafe fn raw(n: u64, a: [u64; 6]) -> u64 {
    let r;
    asm!("syscall", inlateout("rax") n => r, in("rdi") a[0], in("rsi") a[1], in("rdx") a[2], in("r10") a[3], in("r8") a[4], in("r9") a[5], out("rcx") _, out("r11") _);
    r
}
/// arm64 numaraları ve bayrakları ile, çekirdeğin arm64'te yaptığı gibi.
pub unsafe fn syscall(nr: u64, a: u64, b: u64, c: u64, d: u64, e: u64, f: u64) -> u64 {
    let open = |v: u64| v & !0o340000 | (v & 0o40000) << 2 | (v & 0o100000) << 2; // O_DIRECTORY, O_NOFOLLOW
    let n = match nr {
        48 => 269, 56 => return raw(257, [a, b, open(c), d, 0, 0]), 57 => 3, 61 => 217, 63 => 0, 78 => 267, 17 => 79,
        34 => 258, 35 => 263, 38 => return raw(264, [a, b, c, d, 0, 0]),
        79 | 80 => {
            let mut s = [0u64; 18];
            let r = if nr == 79 { raw(262, [a, b, s.as_mut_ptr() as u64, d, 0, 0]) } else { raw(5, [a, s.as_mut_ptr() as u64, 0, 0, 0, 0]) };
            if r == 0 {
                // x86: dev ino nlink mode uid gid _ rdev size …  arm64: dev ino mode nlink uid gid rdev _ size …
                let to = (if nr == 79 { c } else { b }) as *mut u64;
                let w = |i: usize| (s[i / 2] >> (32 * (i % 2))) as u32;
                let o = [s[0], s[1], w(6) as u64 | s[2] << 32, w(7) as u64 | (w(8) as u64) << 32, s[5], 0, s[6]];
                for (i, v) in o.iter().enumerate() { *to.add(i) = *v; }
                for i in 7..16 { *to.add(i) = 0; }
            }
            return r;
        }
        _ => panic!("beklenmeyen çağrı {nr}"),
    };
    raw(n, [a, b, c, d, e, f])
}
pub unsafe extern "C" fn copy_path(to: *mut u8, from: u64) -> i64 {
    let s = CStr::from_ptr(from as *const c_char).to_bytes_with_nul();
    if s.len() > PATH_MAX { return -1; }
    core::ptr::copy_nonoverlapping(s.as_ptr(), to, s.len());
    s.len() as i64 - 1
}
pub unsafe extern "C" fn copy(_: *mut u8, _: u64, _: usize) -> i64 { unreachable!() }

struct Rng(u64);
impl Rng { fn n(&mut self, m: usize) -> usize { self.0 ^= self.0 << 13; self.0 ^= self.0 >> 7; self.0 ^= self.0 << 17; (self.0 >> 20) as usize % m } }

const CWD: u64 = -100i64 as u64;
type Call = (u64, [u64; 4]);

unsafe fn fast(t: &Thread, c: Call) -> Option<i64> {
    let mut f = inside::Frame { x: [0; 32] };
    f.x[..4].copy_from_slice(&c.1);
    f.x[8] = c.0;
    (inside::answer(&mut f, t) == 1).then_some(f.x[0] as i64)
}
fn hidden(n: &str) -> bool { n.starts_with(".proot") }
/// Ad → tür, izin, içerik.
fn tree(root: &str) -> BTreeMap<String, String> {
    fn go(dir: &str, pre: &str, out: &mut BTreeMap<String, String>) {
        for e in fs::read_dir(dir).unwrap().flatten() {
            let n = e.file_name().into_string().unwrap();
            if hidden(&n) { continue; }
            let (p, m) = (format!("{dir}/{n}"), e.metadata().unwrap());
            let what = if m.is_symlink() { format!("-> {}", fs::read_link(&p).unwrap().display()) }
                else if m.is_dir() { format!("d {:o}", m.mode() & 0o7777) }
                else { format!("f {:o} {}", m.mode() & 0o7777, m.len()) };
            out.insert(format!("{pre}/{n}"), what);
            if m.is_dir() && !m.is_symlink() { go(&p, &format!("{pre}/{n}"), out); }
        }
    }
    let mut out = BTreeMap::new();
    go(root, "", &mut out);
    out
}

fn main() {
    let arg: Vec<String> = std::env::args().collect();
    let (base, count) = (&arg[1], arg[2].parse::<usize>().unwrap());
    let (guest, plain) = (format!("{base}/kok"), format!("{base}/duz"));
    for r in [&guest, &plain] { fs::create_dir_all(format!("{r}/ev")).unwrap(); fs::create_dir_all(format!("{r}/bagli/ic")).unwrap(); }
    fs::create_dir(format!("{guest}/.proot.l2s")).unwrap();
    let t;
    let sh;
    unsafe {
        let map = |at: u64, len: usize| assert_eq!(mmap(at as _, len, 3, 0x4032, -1, 0) as u64, at);
        map(SHARED_ADDRESS, core::mem::size_of::<Shared>());
        map(AREAS_ADDRESS, AREA as usize * 8);
        sh = &mut *(SHARED_ADDRESS as *mut Shared);
        let me = fs::metadata(&guest).unwrap();
        (sh.real_uid, sh.real_gid) = (me.uid(), me.gid());
        assert!(sh.rootfs.set(guest.as_bytes()) && sh.tmp_dir.set(b"/olmayan/gecici") && sh.binds.set(b"/bagli/ic\0"));
        t = &mut sh.threads[1];
        let id = Ids { r: 1000, e: 1000, s: 1000, fs: 1000 };
        *t = Thread { tid: 1, signals: 0, uid: id, gid: id, pid: 1, group_count: 0, umask: 0o022, groups: [0; GROUPS] };
    }
    if let Some(list) = arg.get(4) {
        // Bir programın kaydedilmiş işlemleri: kaçı hızlı yoldan?
        std::env::set_current_dir(format!("{guest}/ev/proje")).unwrap();
        let (mut fast_ones, mut all) = (BTreeMap::new(), BTreeMap::new());
        for line in fs::read_to_string(list).unwrap().lines() {
            let f: Vec<&str> = line.splitn(5, ' ').collect();
            let o = |i: usize| u64::from_str_radix(f[i], 8).unwrap();
            let (nr, mut names) = (f[0].parse::<u64>().unwrap(), f[4].split('\t'));
            *all.entry(nr).or_insert(0) += 1;
            if f[1] != "-100" || !matches!(nr, 34 | 35 | 38 | 56) { continue; }
            let (p, q) = (CString::new(names.next().unwrap()).unwrap(), CString::new(names.next().unwrap_or("")).unwrap());
            let (p, q) = (p.as_ptr() as u64, q.as_ptr() as u64);
            let flags = o(2) & !0o600000 | (o(2) & 0o200000) >> 2 | (o(2) & 0o400000) >> 2;
            let a = match nr { 56 => [CWD, p, flags, o(3)], 34 => [CWD, p, o(2), 0], 35 => [CWD, p, o(2), 0], _ => [CWD, p, CWD, q] };
            let r = unsafe { fast(t, (nr, a)) };
            if r.is_some() { *fast_ones.entry(nr).or_insert(0) += 1; }
            let r = r.unwrap_or_else(|| unsafe { syscall(nr, a[0], a[1], a[2], a[3], 0, 0) as i64 });
            if nr == 56 && r >= 0 { unsafe { raw(3, [r as u64, 0, 0, 0, 0, 0]); } }
        }
        for (nr, n) in all { println!("{}: {n} işlem, {} hızlı yoldan", match nr { 34 => "klasör", 35 => "silme", 38 => "taşıma", 56 => "oluşturma", _ => "başka" }, fast_ones.get(&nr).unwrap_or(&0)); }
        return;
    }
    let mut r = Rng(0x9e37_79b9_7f4a_7c15 ^ arg[3].parse::<u64>().unwrap() << 7);
    let (mut answered, mut total) = (BTreeMap::new(), BTreeMap::new());
    let names = ["a", "b", "c", "d", "l"];
    for i in 0..count {
        let path = |r: &mut Rng| {
            let mut p = String::from("/ev");
            for _ in 0..1 + r.n(3) { p += "/"; p += match r.n(30) { 0 => "..", 1 => ".", _ => names[r.n(5)] }; }
            if r.n(40) == 0 { p = "/bagli/ic".into(); } else if r.n(60) == 0 { p = "/bagli".into(); } else if r.n(60) == 0 { p += "/"; }
            p
        };
        let (p, q) = (path(&mut r), path(&mut r));
        // Kökün dışına çıkan yollar düz klasörde başka yere gider
        let out = |p: &str| { let mut n = 0i32; p.split('/').filter(|s| !s.is_empty()).any(|s| { n += if s == ".." { -1 } else if s == "." { 0 } else { 1 }; n < 1 }) };
        if out(&p) || out(&q) { continue; }
        unsafe { (*(t as *const Thread as *mut Thread)).umask = [0o022, 0o077, 0o002, 0][r.n(4)]; }
        let umask = t.umask as u64;
        let mode = [0o666, 0o777, 0o444, 0o600, 0o644, 0o1777, 0o200][r.n(7)] as u64;
        let flags = [0o101, 0o1101, 0o302, 0o2000301, 0o102, 0o2101, 0, 2][r.n(8)] as u64;
        let (kind, nr) = [("aç", 56), ("aç", 56), ("aç", 56), ("klasör", 34), ("sil", 35), ("klasör sil", 35), ("taşı", 38), ("taşı", 38), ("bağ", 0)][r.n(9)];
        if kind == "bağ" {
            if !p.starts_with("/ev") { continue; } // "../a" ikisinin de dışına çıkar
            let to = ["a", "../a", "b/c", "yok"][r.n(4)];
            let x = symlink(to, format!("{guest}{p}")).map_err(|e| e.raw_os_error());
            let y = symlink(to, format!("{plain}{p}")).map_err(|e| e.raw_os_error());
            assert_eq!(x, y, "{i} bağ {p}");
            continue;
        }
        // Klasörlerin gerçek izni proot-rs'te hep en az 700'dür
        let args = |p: u64, q: u64| match kind {
            "aç" => [CWD, p, flags, mode], "klasör" => [CWD, p, mode | 0o700, 0], "sil" => [CWD, p, 0, 0],
            "klasör sil" => [CWD, p, 0x200, 0], _ => [CWD, p, CWD, q],
        };
        let c = |s: String| CString::new(s).unwrap();
        // Yarısı, klasörün tanıtıcısına göre
        let rel = r.n(2) == 0 && !p.starts_with("/bagli") && kind != "taşı";
        let dir = fs::File::open(format!("{guest}/ev")).unwrap();
        let (gp, gq) = (c(if rel { p[4..].to_string() } else { p.clone() }), c(q.clone()));
        let mut call = args(gp.as_ptr() as u64, gq.as_ptr() as u64);
        if rel { use std::os::fd::AsRawFd; call[0] = dir.as_raw_fd() as u64; }
        // Çekirdeğin kendisi: konuğun umask'ı ile
        let real = |root: &str| unsafe {
            let (p, q) = (c(format!("{root}{p}")), c(format!("{root}{q}")));
            let mut a = args(p.as_ptr() as u64, q.as_ptr() as u64);
            if kind == "aç" { a[3] &= !umask; } else if kind == "klasör" { a[2] &= !umask; }
            syscall(nr, a[0], a[1], a[2], a[3], 0, 0) as i64
        };
        let want = real(&plain);
        let got = unsafe { fast(t, (nr, call)) };
        *total.entry(kind).or_insert(0) += 1;
        let bound = |p: &str| p == "/bagli" || p.starts_with("/bagli/");
        if let Some(got) = got {
            assert!(!bound(&p) || want < 0 || kind == "aç" && flags & 0o100 == 0, "{i} {kind} {p}: bağlı klasör hızlı yoldan");
            *answered.entry(kind).or_insert(0) += 1;
        }
        let got = got.unwrap_or_else(|| real(&guest));
        let same = if want >= 0 && nr == 56 { got >= 0 } else { got == want };
        assert!(same, "{i} {kind} {p} {q} bayrak {flags:o} izin {mode:o}: {got}, çekirdek {want}");
        for fd in [got, want] { if nr == 56 && fd >= 0 { unsafe {
            if flags & 3 != 0 { let text = [b'x'; 64]; raw(1, [fd as u64, text.as_ptr() as u64, r.n(64) as u64 * 0 + 7, 0, 0, 0]); }
            raw(3, [fd as u64, 0, 0, 0, 0, 0]);
        } } }
        if i % 50 == 0 || got != want && nr != 56 { assert_eq!(tree(&guest), tree(&plain), "{i} {kind} {p} {q}"); }
    }
    assert_eq!(tree(&guest), tree(&plain));
    for (k, n) in &total { println!("{k}: {n} işlem, %{} hızlı yoldan", answered.get(k).unwrap_or(&0) * 100 / n); }

    // Sahiplik dosyaları: gerçekte herkesin, konuğa göre root'un
    let meta = |f: &str| format!("{guest}/ev/.proot-meta-file.{f}.meta");
    let g = |f: &str| format!("{guest}/ev/{f}");
    let clear = || { let _ = fs::set_permissions(g(""), fs::Permissions::from_mode(0o755)); for e in fs::read_dir(g("")).unwrap().flatten() { let p = e.path(); if p.is_dir() && !p.is_symlink() { fs::remove_dir_all(p).unwrap() } else { fs::remove_file(p).unwrap() } } };
    let s = |p: &str| CString::new(format!("/ev/{p}")).unwrap();
    let un = |p: &CString, f| unsafe { fast(t, (35, [CWD, p.as_ptr() as u64, f, 0])) };
    let mv = |p: &CString, q: &CString| unsafe { fast(t, (38, [CWD, p.as_ptr() as u64, CWD, q.as_ptr() as u64])) };
    let mk = |p: &CString, m| unsafe { fast(t, (56, [CWD, p.as_ptr() as u64, 0o301, m])) };
    clear();
    fs::write(g("a"), "1").unwrap(); fs::write(meta("a"), "600\n0\n0\n").unwrap();
    assert_eq!(mv(&s("a"), &s("b")), Some(0)); assert!(!fs::exists(meta("a")).unwrap()); assert_eq!(fs::read_to_string(meta("b")).unwrap(), "600\n0\n0\n");
    fs::write(g("c"), "2").unwrap(); assert_eq!(mv(&s("c"), &s("b")), Some(0)); assert!(!fs::exists(meta("b")).unwrap(), "eskinin sahibi kaldı");
    fs::write(meta("b"), "644\n0\n0\n").unwrap(); assert_eq!(un(&s("b"), 0), Some(0)); assert!(!fs::exists(meta("b")).unwrap());
    fs::write(meta("b"), "644\n0\n0\n").unwrap(); assert_eq!(mk(&s("b"), 0o644), None, "artık sahiplik dosyası"); clear();
    // root'un klasörü
    fs::create_dir(g("k")).unwrap(); fs::write(g("k/x"), "").unwrap(); fs::write(meta("k"), "755\n0\n0\n").unwrap();
    assert_eq!(mk(&s("k/y"), 0o644), None); assert_eq!(un(&s("k/x"), 0), None); assert_eq!(mv(&s("k/x"), &s("z")), None); fs::write(g("w"), "").unwrap(); assert_eq!(mv(&s("w"), &s("k/w")), None);
    assert!(fs::exists(g("k/x")).unwrap() && fs::exists(g("w")).unwrap());
    // root'un dosyası, içinde artık kalan klasör, sabit bağlantı, gizli adlar, soket
    fs::write(g("r"), "").unwrap(); fs::write(meta("r"), "644\n0\n0\n").unwrap();
    assert_eq!(unsafe { fast(t, (56, [CWD, s("r").as_ptr() as u64, 0o101, 0o644])) }, Some(-13));
    fs::create_dir(g("o")).unwrap(); fs::write(g("o/.proot-meta-file.q.meta"), "").unwrap(); assert_eq!(un(&s("o"), 0x200), None);
    let linked = format!("{guest}/.proot.l2s/5"); fs::write(&linked, "").unwrap(); symlink(&linked, g("h")).unwrap(); fs::write(g("n"), "").unwrap();
    assert_eq!(un(&s("h"), 0), None); assert_eq!(mv(&s("h"), &s("h2")), None); assert_eq!(mv(&s("n"), &s("h")), None); assert_eq!(unsafe { fast(t, (56, [CWD, s("h").as_ptr() as u64, 0o101, 0o644])) }, None);
    assert_eq!(mk(&s(".proot-x"), 0o644), None); let _sock = std::os::unix::net::UnixListener::bind(g("s")).unwrap(); assert_eq!(un(&s("s"), 0), None);
    // uzun adlar: sahiplik dosyasının adı sığmaz
    let (u1, u2) = ("u".repeat(250), "v".repeat(250)); assert!(mk(&s(&u1), 0o644).unwrap() >= 0); assert_eq!(mv(&s(&u1), &s(&u2)), Some(0)); assert_eq!(mv(&s(&u2), &s("kisa")), None); assert_eq!(un(&s(&u2), 0), Some(0));
    // root: yeni dosyası sahiplik dosyası ister, silmesi istemez; setuid programı da yavaş yoldan
    let set = |r, e| unsafe { (*(t as *const Thread as *mut Thread)).uid = Ids { r, e, s: e, fs: e } };
    set(0, 0); assert_eq!(mk(&s("root"), 0o644), None); assert_eq!(un(&s("k/x"), 0), Some(0)); set(1000, 1001); assert_eq!(mk(&s("setuid"), 0o644), None);
    println!("sahiplik: doğru");
}
