#!/usr/bin/env python3
"""madlad: on-device translation of MacAndreas text lines with Google's MADLAD-400 3B machine-translation
model (Apache-2.0, 450 target languages), run by MLX on the Apple silicon GPU. Same interface as
tools/translate (Apple's Translation framework). Run it through tools/madlad/madlad, which finds a Python.

  madlad --setup                     private Python venv + MLX + the model, under
                                     ~/Library/Application Support/MacAndreas/madlad (MADLAD_HOME overrides);
                                     progress "downloaded N of M MB" on stderr; safe to rerun (resumes, verifies)
  madlad --to <code> [--from en] [--in file.jsonl] [--out file.jsonl] [--batch N] [--beam N]
      JSON lines {"id": n, "text": "..."} in, the same ids in the same order out (stdin/stdout by default).
      Progress on stderr as "translated N of M", then one "summary: ..." line.
      --batch: sentences decoded together on the GPU (default 16). --beam 4: beam search,
      somewhat better wording (mostly in smaller languages) at about a quarter of the speed.
  madlad --status [--to <code>]      installed / needs-download / unsupported (exit 0 / 2 / 3)
  madlad --list                      every target language as JSON lines {"code", "name", "tag", "status"}
  madlad --remove                    delete the venv, Python and model (everything under MADLAD_HOME)

Exit codes: 0 done, 1 usage, input or network error, 2 setup needed, 3 unsupported (language or Mac).
Placeholders (⟦anything⟧, [N], {N}) must survive: an output that loses or mangles one is repaired if the
brackets were only respaced or swapped, else retranslated split at the placeholders, else left in English.
⟦…⟧ go to the model as {900}, {901}, ... (it keeps those far better). Each line of a text is translated on its
own, with its surrounding whitespace kept. Very short lines sometimes come out as web debris ("& # 160; Ie")
or a stutter; those, and outputs that merely copy the English, are tried again with beam search (then with a
lowercase first letter); still bad -> left in English and counted as failed.
The source language is detected by the model (--from is accepted and ignored, as are tools/translate's
--strategy and --mark).
MADLAD_DTYPE=bfloat16 runs the activations in bfloat16: ~0.5 GB less memory, no faster on M1, ~90% of
outputs identical (float16 overflows in this model).

Model: translate-studio/MADLAD400-3B-MT-int5-MLX (5-bit MLX quantisation of google/madlad400-3b-mt,
Apache-2.0, 2.2 GB), else aufklarer/MADLAD400-3B-MT-MLX int4 (1.8 GB) if the first cannot be fetched.
HF_TOKEN (a Hugging Face access token: MacAndreas's optional Hugging Face sign-in) downloads them as that
account (Hugging Face's limits for signed-in users; a repository that asks for an account); it goes to curl
on its standard input, never on a command line, and is dropped if Hugging Face refuses it.
Both pinned to a revision and checked by SHA-256. The T5 encoder-decoder below is written straight against
MLX's quantised matmul; nothing else (no PyTorch, no transformers) is installed.
"""
import json
import math
import os
import platform
import re
import shutil
import subprocess
import sys
import time

HOME_DIR = os.environ.get("MADLAD_HOME") or os.path.expanduser("~/Library/Application Support/MacAndreas/madlad")
VENV = os.path.join(HOME_DIR, "venv")
VENV_PYTHON = os.path.join(VENV, "bin", "python3")
MODELS_DIR = os.path.join(HOME_DIR, "models")
STATE = os.path.join(HOME_DIR, "setup.json")
HERE = os.path.dirname(os.path.abspath(__file__))
PACKAGES = ["mlx==0.32.5", "sentencepiece==0.2.3"]

MODELS = [
    {"name": "madlad400-3b-mt-int5-mlx", "repo": "translate-studio/MADLAD400-3B-MT-int5-MLX",
     "revision": "9dab1b0ff47ef114deda120024be14cda8c84e1d",
     "files": [("spiece.model", 4427844, "ef11ac9a22c7503492f56d48dce53be20e339b63605983e9f27d2cd0e0f3922c"),
               ("model.safetensors", 2205693085, "860cf62303a0d857c793b615fe626cdd6c63893ac439616ae45084a1a31d9ebf")]},
    {"name": "madlad400-3b-mt-int4-mlx", "repo": "aufklarer/MADLAD400-3B-MT-MLX",
     "revision": "e442b3cd3c3361bf33812b5b9b2f492f3f7d5b32",
     "files": [("int4/spiece.model", 4427844, "ef11ac9a22c7503492f56d48dce53be20e339b63605983e9f27d2cd0e0f3922c"),
               ("int4/model.safetensors", 1838528227, "a80066130848e6a3245b3df2e0ca25a52cee1b2b581214f7a9396b039b4d453a")]},
]

usage = """\
usage: madlad --to <code> [--from en] [--in file.jsonl] [--out file.jsonl] [--batch N] [--beam N]
       madlad --setup                  venv, MLX and the model (~2.3 GB) under MADLAD_HOME
       madlad --status [--to <code>]   exit 0 installed, 2 needs setup, 3 unsupported
       madlad --list                   JSON lines {"code", "name", "tag", "status"}
       madlad --remove                 delete everything --setup made

Input and output are JSON lines {"id": n, "text": "..."}; placeholders ⟦…⟧, [N] and {N} are kept intact.
Codes are BCP 47 as MacAndreas uses them: de, fr, pt, pt-PT, zh-Hans, zh-Hant, nb, gd, cy, ...
MADLAD_HOME: """ + HOME_DIR


def fail(message, code=1):
    sys.stderr.write(f"madlad: {message}\n")
    sys.exit(code)


def note(message):
    sys.stderr.write(message + "\n")
    sys.stderr.flush()


class Options:
    mode = "translate"
    source = "en"
    to = None
    input = None
    output = None
    batch = 16
    beam = 1


def parse_options(args):
    o = Options()
    i = 0

    def value(flag):
        nonlocal i
        i += 1
        if i >= len(args):
            fail(f"{flag} needs a value (see --help)")
        return args[i]

    while i < len(args):
        a = args[i]
        if a == "--from": o.source = value(a)
        elif a == "--to": o.to = value(a)
        elif a == "--in": o.input = value(a)
        elif a == "--out": o.output = value(a)
        elif a == "--batch":
            v = value(a)
            if not v.isdigit() or int(v) < 1:
                fail("--batch needs a positive number")
            o.batch = int(v)
        elif a == "--beam":
            v = value(a)
            if not v.isdigit() or not 1 <= int(v) <= 8:
                fail("--beam needs a number from 1 to 8")
            o.beam = int(v)
        elif a == "--strategy": value(a)
        elif a == "--mark": pass
        elif a in ("--setup", "--download"): o.mode = "setup"
        elif a == "--status": o.mode = "status"
        elif a == "--list": o.mode = "list"
        elif a == "--remove": o.mode = "remove"
        elif a == "--selftest": o.mode = "selftest"
        elif a in ("-h", "--help"): o.mode = "help"
        else: fail(f"unknown argument {a} (see --help)")
        i += 1
    if o.mode == "translate" and o.to is None:
        fail("--to <language code> is required (see --help)")
    return o


def load_languages():
    with open(os.path.join(HERE, "languages.json"), encoding="utf-8") as f:
        return json.load(f)


ALIASES = {"zh-Hans": "zh", "zh-CN": "zh", "zh-SG": "zh", "zh-TW": "zh-Hant", "zh-HK": "zh-Hant", "zh-MO": "zh-Hant",
           "nb": "no", "iw": "he", "in": "id", "ji": "yi", "jw": "jv", "tl": "fil", "mo": "ro", "pt-BR": "pt",
           "ckb-IQ": "ckb", "sr-Cyrl": "sr", "ms-Latn": "ms", "uz-Latn": "uz", "pa-Guru": "pa", "en-simple": "en-x-simple"}


def resolve(code, languages):
    """The MADLAD language for a MacAndreas code: as written, an alias, or without its region
    (pt-PT -> pt, en-AU -> en, es-419 -> es); a script is never dropped (sr-Latn is not sr)."""
    by_code = {l["code"].lower(): l for l in languages}
    c = code.replace("_", "-")
    while True:
        c = ALIASES.get(c, c)
        if c.lower() in by_code:
            return by_code[c.lower()]
        parts = c.split("-")
        last = parts[-1]
        if len(parts) < 2 or not (len(last) == 2 and last.isalpha() or len(last) == 3 and last.isdigit()):
            return None
        c = "-".join(parts[:-1])


def installed_model():
    """The model --setup finished installing, if its venv and files are still there."""
    try:
        with open(STATE, encoding="utf-8") as f:
            state = json.load(f)
        model = next(m for m in MODELS if m["name"] == state["model"])
    except (OSError, ValueError, KeyError, StopIteration):
        return None
    folder = os.path.join(MODELS_DIR, model["name"])
    for path, size, _ in model["files"]:
        p = os.path.join(folder, os.path.basename(path))
        if not os.path.isfile(p) or os.path.getsize(p) != size:
            return None
    if not os.access(VENV_PYTHON, os.X_OK):
        return None
    return model


def unsupported_reason():
    if sys.platform != "darwin":
        return "MADLAD here runs on MLX, which needs macOS on Apple silicon"
    arm = subprocess.run(["/usr/sbin/sysctl", "-n", "hw.optional.arm64"], capture_output=True, text=True).stdout.strip()
    if arm != "1":
        return "MLX needs an Apple silicon Mac (M1 or later)"
    version = tuple(int(x) for x in (platform.mac_ver()[0] or "0").split(".")[:2])
    if version < (14, 0):
        return "MLX needs macOS 14 or later"
    return None


def run_quiet(cmd, what):
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode != 0:
        sys.stderr.write(r.stdout[-4000:] + r.stderr[-4000:])
        fail(f"{what} failed (exit {r.returncode})")
    return r.stdout


def sha256(path):
    import hashlib
    h = hashlib.sha256()
    with open(path, "rb") as f:
        while True:
            b = f.read(8 << 20)
            if not b:
                return h.hexdigest()
            h.update(b)


def hf_token():
    t = (os.environ.get("HF_TOKEN") or "").strip()
    return t if re.fullmatch(r"[A-Za-z0-9_\-]{8,200}", t) else None


def download_model(model):
    """Each file into models/<name>/ through curl (resumable, the system's certificates), with
    "downloaded N of M MB" on stderr; each is checked against its SHA-256 once downloaded, and a file
    already in place with the right size is kept. False when the repository does not have it (404)."""
    folder = os.path.join(MODELS_DIR, model["name"])
    os.makedirs(folder, exist_ok=True)
    total = sum(size for _, size, _ in model["files"])
    mb = lambda n: n // 1_000_000
    have = {}
    for path, size, digest in model["files"]:
        dest = os.path.join(folder, os.path.basename(path))
        have[path] = size if os.path.isfile(dest) and os.path.getsize(dest) == size else 0
    step = max(1, mb(total) // 200)
    last = -1

    def progress(force=False):
        nonlocal last
        n = mb(sum(have.values()))
        if force or n >= last + step:
            note(f"downloaded {n} of {mb(total)} MB")
            last = n

    progress(True)
    token = hf_token()
    if token:
        note("downloading with your Hugging Face account")
    for path, size, digest in model["files"]:
        dest = os.path.join(folder, os.path.basename(path))
        if have[path] == size:
            continue
        part = dest + ".part"
        url = f"https://huggingface.co/{model['repo']}/resolve/{model['revision']}/{path}"
        for attempt in range(6):
            if os.path.isfile(part) and os.path.getsize(part) > size:
                os.remove(part)
            cmd = ["/usr/bin/curl", "-fsSL", "--retry", "3", "--connect-timeout", "20", "-o", part, url]
            if os.path.isfile(part) and os.path.getsize(part) > 0:
                cmd[1:1] = ["-C", "-"]
            if token:
                cmd[1:1] = ["-K", "-"]
            proc = subprocess.Popen(cmd, stdin=subprocess.PIPE if token else subprocess.DEVNULL,
                                    stderr=subprocess.PIPE, text=True)
            if token:
                proc.stdin.write(f'header = "Authorization: Bearer {token}"\n')
                proc.stdin.close()
            try:
                while proc.poll() is None:
                    time.sleep(0.5)
                    have[path] = os.path.getsize(part) if os.path.isfile(part) else 0
                    progress()
            finally:
                if proc.poll() is None:
                    proc.terminate()
                    proc.wait()
            err = proc.stderr.read().strip()
            have[path] = os.path.getsize(part) if os.path.isfile(part) else 0
            if proc.returncode == 0 and have[path] == size:
                break
            if proc.returncode == 22 and token and ("401" in err or "403" in err):
                note("madlad: Hugging Face didn't accept your account's token; downloading without it")
                token = None
                continue
            if proc.returncode == 22 and "404" in err:
                return False
            note(f"madlad: download of {path} stopped ({err or 'exit %d' % proc.returncode}); retrying")
            time.sleep(min(30, 2 ** attempt))
        else:
            fail(f"could not download {url}")
        progress()
        note(f"checking {os.path.basename(path)}")
        if sha256(part) != digest:
            os.remove(part)
            fail(f"{path} from {model['repo']} does not match its SHA-256; deleted, rerun --setup")
        os.replace(part, dest)
    if last != mb(total):
        progress(True)
    return True


def run_setup(o):
    reason = unsupported_reason()
    if reason:
        fail(reason, 3)
    started = time.time()
    os.makedirs(HOME_DIR, exist_ok=True)
    py = sys.executable
    if sys.version_info < (3, 10):
        fail(f"{py} is Python {platform.python_version()}; MLX needs 3.10 or later (run tools/madlad/madlad, "
             "which fetches one)", 3)

    if os.path.realpath(sys.prefix) != os.path.realpath(VENV):
        ok = os.access(VENV_PYTHON, os.X_OK) and subprocess.run(
            [VENV_PYTHON, "-c", "import sys; sys.exit(sys.version_info < (3, 10))"], capture_output=True).returncode == 0
        if not ok:
            note(f"creating a Python {platform.python_version()} venv in {VENV}")
            shutil.rmtree(VENV, ignore_errors=True)
            run_quiet([py, "-m", "venv", VENV], "creating the venv")

    check = "import importlib.metadata as m, sys; sys.exit(any(m.version(p.split('==')[0]) != p.split('==')[1] for p in sys.argv[1:]))"
    if subprocess.run([VENV_PYTHON, "-c", check, *PACKAGES], capture_output=True).returncode != 0:
        note(f"installing {', '.join(PACKAGES)} (about 85 MB)")
        run_quiet([VENV_PYTHON, "-m", "pip", "install", "--disable-pip-version-check", "--no-input", "-q",
                   "--only-binary", ":all:", *PACKAGES], "pip install")

    chosen = None
    for model in MODELS:
        note(f"model {model['repo']} @ {model['revision'][:12]}")
        if download_model(model):
            chosen = model
            break
        note(f"madlad: {model['repo']} is not available; trying the next model")
    if not chosen:
        fail("no model could be downloaded")
    with open(STATE + ".part", "w", encoding="utf-8") as f:
        json.dump({"model": chosen["name"], "repo": chosen["repo"], "revision": chosen["revision"],
                   "packages": PACKAGES, "python": platform.python_version()}, f, indent=1)
    os.replace(STATE + ".part", STATE)
    for model in MODELS:
        if model is not chosen:
            shutil.rmtree(os.path.join(MODELS_DIR, model["name"]), ignore_errors=True)

    note("testing the model")
    r = subprocess.run([VENV_PYTHON, "-I", os.path.abspath(__file__), "--selftest"], stdout=subprocess.PIPE, text=True)
    if r.returncode != 0:
        fail("the model did not load or translate (see above)")
    note(r.stdout.strip())
    note(f"setup done in {time.time() - started:.0f} s; {du(HOME_DIR) / 1e9:.1f} GB in {HOME_DIR}")
    return 0


def du(path):
    total = 0
    for root, _, files in os.walk(path):
        for f in files:
            p = os.path.join(root, f)
            if not os.path.islink(p):
                total += os.path.getsize(p)
    return total


def run_remove(o):
    if os.path.isdir(HOME_DIR):
        shutil.rmtree(HOME_DIR)
        note(f"removed {HOME_DIR}")
    return 0


def run_status(o):
    reason = unsupported_reason()
    languages = load_languages()
    lang = resolve(o.to, languages) if o.to else None
    if reason or (o.to and not lang):
        if o.to:
            print(f"{o.to} unsupported {lang['name'] if lang else ''}".rstrip())
        note(reason or f"{o.to} is not one of MADLAD-400's languages (see madlad --list)")
        return 3
    model = installed_model()
    status = "installed" if model else "needs-download"
    if o.to:
        print(f"{o.to} {status} {lang['name']}")
    note(f"MADLAD-400 ({model['repo']}) is installed in {HOME_DIR}" if model
         else f"MADLAD-400 is not set up on this Mac; run: madlad --setup (about 2.3 GB)")
    return 0 if model else 2


def run_list(o):
    status = "unsupported" if unsupported_reason() else "installed" if installed_model() else "needs-download"
    for l in sorted(load_languages(), key=lambda l: l["code"]):
        print(json.dumps({"code": l["code"], "name": l["name"], "tag": l["tag"], "status": status}, ensure_ascii=False))
    return 0


PLACEHOLDER = re.compile(r"⟦[^⟦⟧\n]{1,32}⟧|\[[0-9]{1,4}\]|\{[0-9]{1,4}\}")
LOOSE_PLACEHOLDER = re.compile(r"[⟦\[［【〔〖{｛(（]\s*([0-9]{1,4})\s*[⟧\]］】〕〗}｝)）]")


def placeholders(s):
    return sorted(PLACEHOLDER.findall(s))


def has_words(s):
    return any(c.isalpha() for c in PLACEHOLDER.sub("", s))


def repaired(output, expected):
    """Put back placeholders whose brackets were respaced or swapped, if that makes the set match exactly."""
    by_number = {}
    for p in expected:
        digits = "".join(c for c in p if c.isascii() and c.isdigit())
        if not digits:
            continue
        if by_number.get(digits, p) != p:
            return None
        by_number[digits] = p
    if not by_number:
        return None
    fixed = LOOSE_PLACEHOLDER.sub(lambda m: by_number.get(m.group(1), m.group(0)), output)
    return fixed if placeholders(fixed) == expected else None


MASKABLE = re.compile(r"⟦[^⟦⟧\n]{1,32}⟧")


def masked(s):
    """⟦…⟧ reach MADLAD as byte-fallback tokens, which it often drops, mistranslates (⟦JUMP⟧) or lets run on;
    {N} it copies reliably. So each ⟦…⟧ goes to the model as {900}, {901}, ... (numbers the text does not
    use) and comes back through `unmasked`. Returns (text for the model, {"{900}": "⟦…⟧", ...})."""
    found = list(dict.fromkeys(MASKABLE.findall(s)))
    if not found:
        return s, {}
    used = set(re.findall(r"\{([0-9]{1,4})\}", s))
    numbers = (str(n) for n in range(900, 10000) if str(n) not in used)
    table = {p: "{" + next(numbers) + "}" for p in found}
    return MASKABLE.sub(lambda m: table[m.group(0)], s), {v: k for k, v in table.items()}


def unmasked(s, table):
    if not table:
        return s
    numbers = {k[1:-1]: v for k, v in table.items()}
    return LOOSE_PLACEHOLDER.sub(lambda m: numbers.get(m.group(1), m.group(0)), s)


def pieces(s):
    """The text cut at its placeholders: (text, is_placeholder) pieces that join back to the original."""
    out, pos = [], 0
    for m in PLACEHOLDER.finditer(s):
        if m.start() > pos:
            out.append((s[pos:m.start()], False))
        out.append((m.group(0), True))
        pos = m.end()
    if pos < len(s):
        out.append((s[pos:], False))
    return out


def trimmed_parts(s):
    core = s.strip()
    if not core:
        return s, "", ""
    a = s.index(core)
    return s[:a], core, s[a + len(core):]


def map_name(k):
    """aufklarer's Hugging Face-style tensor names -> translate-studio's (used here)."""
    k = k.replace("shared.", "sharedEmbed.").replace("lm_head.", "lmHead.").replace("final_layer_norm", "normOut")
    m = re.match(r"(encoder|decoder)\.block\.(\d+)\.layer\.(\d)\.(.*)", k)
    if not m:
        return k
    stack, i, sub, rest = m.group(1), int(m.group(2)), int(m.group(3)), m.group(4)
    if "relative_attention_bias" in rest:
        return f"{stack}.relBias.weight"
    names = ({0: ("attn", "attnNorm"), 1: ("ff", "ffNorm")} if stack == "encoder" else
             {0: ("selfAttn", "selfNorm"), 1: ("crossAttn", "crossNorm"), 2: ("ff", "ffNorm")})[sub]
    if rest.startswith("layer_norm."):
        return f"{stack}.layers.{i}.{names[1]}.{rest[len('layer_norm.'):]}"
    rest = re.sub(r"^(SelfAttention|EncDecAttention|DenseReluDense)\.", "", rest).replace("wi_0", "wi0").replace("wi_1", "wi1")
    return f"{stack}.layers.{i}.{names[0]}.{rest}"


class MADLAD:
    EOS, START = 2, 0

    def __init__(self, folder):
        import mlx.core as mx
        import sentencepiece
        self.mx = mx
        mx.set_cache_limit(256 << 20)
        self.sp = sentencepiece.SentencePieceProcessor(model_file=os.path.join(folder, "spiece.model"))
        raw = {map_name(k): v for k, v in mx.load(os.path.join(folder, "model.safetensors")).items()}
        dt = self.dtype = getattr(mx, os.environ.get("MADLAD_DTYPE", "float32"))
        self.norm = {k[:-len(".weight")]: v.astype(dt) for k, v in raw.items()
                     if k.endswith("Norm.weight") or k.endswith("normOut.weight")}
        self.quant = {}
        for k in raw:
            if k.endswith(".scales"):
                p = k[:-len(".scales")]
                w, s, b = raw[p + ".weight"], raw[p + ".scales"], raw[p + ".biases"]
                for gs in (64, 32, 128):
                    inner = s.shape[-1] * gs
                    if (w.shape[-1] * 32) % inner == 0 and (w.shape[-1] * 32) // inner in (2, 3, 4, 5, 6, 8):
                        break
                self.quant[p] = (w, s.astype(dt), b.astype(dt), gs, (w.shape[-1] * 32) // inner)
        self.d_model = self.norm["encoder.normOut"].shape[0]
        self.heads = raw["encoder.relBias.weight"].shape[1]
        self.d_kv = self.quant["encoder.layers.0.attn.q"][1].shape[0] // self.heads
        self.n_enc = 1 + max(int(k.split(".")[2]) for k in self.quant if k.startswith("encoder.layers."))
        self.n_dec = 1 + max(int(k.split(".")[2]) for k in self.quant if k.startswith("decoder.layers."))
        self.rel = {s: raw[f"{s}.relBias.weight"].astype(dt) for s in ("encoder", "decoder")}
        self.bits = sorted({q[4] for q in self.quant.values()})
        mx.eval(list(self.norm.values()), [q[:3] for q in self.quant.values()], list(self.rel.values()))
        try:
            weights = sum(a.nbytes for q in self.quant.values() for a in q[:3])
            mx.set_wired_limit(min(mx.device_info()["max_recommended_working_set_size"], weights + (1 << 30)))
        except Exception:
            pass
        self._gated = mx.compile(lambda a, b: 0.5 * a * (1.0 + mx.tanh(0.7978845608028654 * (a + 0.044715 * a * a * a))) * b)

    def lin(self, x, name):
        w, s, b, gs, bits = self.quant[name]
        return self.mx.quantized_matmul(x, w, s, b, transpose=True, group_size=gs, bits=bits)

    def embed(self, ids):
        w, s, b, gs, bits = self.quant["sharedEmbed"]
        return self.mx.dequantize(w[ids], s[ids], b[ids], group_size=gs, bits=bits)

    def rms(self, x, name):
        return self.mx.fast.rms_norm(x, self.norm[name], 1e-6)

    def ff(self, x, p):
        return self.lin(self._gated(self.lin(x, p + ".wi0"), self.lin(x, p + ".wi1")), p + ".wo")

    def heads_of(self, x):
        B, L, _ = x.shape
        return x.reshape(B, L, self.heads, self.d_kv).transpose(0, 2, 1, 3)

    def merge(self, x):
        B, H, L, D = x.shape
        return x.transpose(0, 2, 1, 3).reshape(B, L, H * D)

    def position_bias(self, stack, q_len, k_len, q_offset=0):
        """T5's bucketed relative position bias, (1, heads, q_len, k_len)."""
        mx = self.mx
        bidirectional = stack == "encoder"
        rel = mx.arange(k_len)[None, :] - (mx.arange(q_len)[:, None] + q_offset)
        buckets, n = 0, 32
        if bidirectional:
            n //= 2
            buckets = (rel > 0).astype(mx.int32) * n
            rel = mx.abs(rel)
        else:
            rel = -mx.minimum(rel, 0)
        exact = n // 2
        large = exact + (mx.log(mx.maximum(rel, 1).astype(mx.float32) / exact) / math.log(128 / exact)
                         * (n - exact)).astype(mx.int32)
        large = mx.minimum(large, n - 1)
        buckets = buckets + mx.where(rel < exact, rel, large)
        return self.rel[stack][buckets].transpose(2, 0, 1)[None]

    def encode(self, ids, pad_mask):
        mx = self.mx
        x = self.embed(ids)
        L = ids.shape[1]
        mask = (self.position_bias("encoder", L, L) + pad_mask).astype(self.dtype)
        for i in range(self.n_enc):
            p = f"encoder.layers.{i}"
            h = self.rms(x, p + ".attnNorm")
            a = mx.fast.scaled_dot_product_attention(self.heads_of(self.lin(h, p + ".attn.q")), self.heads_of(self.lin(h, p + ".attn.k")),
                                                     self.heads_of(self.lin(h, p + ".attn.v")), scale=1.0, mask=mask)
            x = x + self.lin(self.merge(a), p + ".attn.o")
            x = x + self.ff(self.rms(x, p + ".ffNorm"), p + ".ff")
        return self.rms(x, "encoder.normOut")

    def prepare(self, batch_ids):
        """Encode a batch: the cross-attention keys and values of every decoder layer, and the padding mask."""
        mx = self.mx
        S = max(len(t) for t in batch_ids)
        ids = mx.array([t + [0] * (S - len(t)) for t in batch_ids], dtype=mx.int32)
        valid = mx.array([[1] * len(t) + [0] * (S - len(t)) for t in batch_ids], dtype=mx.bool_)
        pad_mask = mx.where(valid, 0.0, -1e9)[:, None, None, :].astype(self.dtype)
        enc = self.encode(ids, pad_mask)
        cross = []
        for i in range(self.n_dec):
            p = f"decoder.layers.{i}.crossAttn"
            cross.append([self.heads_of(self.lin(enc, p + ".k")), self.heads_of(self.lin(enc, p + ".v"))])
        mx.eval(cross, pad_mask)
        return cross, pad_mask

    def step(self, tok, t, selfkv, cross, pad_mask, bias):
        """One decoder position for every live row: writes its keys/values at t, returns the logits."""
        mx = self.mx
        x = self.embed(tok[:, None])
        for i in range(self.n_dec):
            p = f"decoder.layers.{i}"
            h = self.rms(x, p + ".selfNorm")
            kv = selfkv[i]
            kv[0][:, :, t:t + 1, :] = self.heads_of(self.lin(h, p + ".selfAttn.k"))
            kv[1][:, :, t:t + 1, :] = self.heads_of(self.lin(h, p + ".selfAttn.v"))
            a = mx.fast.scaled_dot_product_attention(self.heads_of(self.lin(h, p + ".selfAttn.q")),
                                                     kv[0], kv[1], scale=1.0, mask=bias)
            x = x + self.lin(self.merge(a), p + ".selfAttn.o")
            h = self.rms(x, p + ".crossNorm")
            a = mx.fast.scaled_dot_product_attention(self.heads_of(self.lin(h, p + ".crossAttn.q")),
                                                     cross[i][0], cross[i][1], scale=1.0, mask=pad_mask)
            x = x + self.lin(self.merge(a), p + ".crossAttn.o")
            x = x + self.ff(self.rms(x, p + ".ffNorm"), p + ".ff")
        return self.lin(self.rms(x, "decoder.normOut"), "lmHead")[:, 0, :]

    def generate(self, batch_ids, limits, beam=1):
        """Greedy (beam 1) or beam-search decoding of a batch; finished sentences leave the batch.
        Returns (token ids, hit_limit) per sentence."""
        mx = self.mx
        n, k = len(batch_ids), beam
        cross, pad_mask = self.prepare(batch_ids)
        if k > 1:
            rep = mx.repeat(mx.arange(n), k)
            cross = [[c[0][rep], c[1][rep]] for c in cross]
            pad_mask = pad_mask[rep]
        B = n * k
        max_len = max(limits)
        chunk = 32
        cap = min(max_len, chunk)
        selfkv = [[mx.zeros((B, self.heads, cap, self.d_kv), self.dtype), mx.zeros((B, self.heads, cap, self.d_kv), self.dtype)] for _ in range(self.n_dec)]
        causal = mx.where(mx.arange(max_len)[None, :] > mx.arange(max_len)[:, None], -1e9, 0.0)
        bias_all = (self.position_bias("decoder", max_len, max_len) + causal[None, None]).astype(self.dtype)
        rows = list(range(n))
        out = [[] for _ in range(n)]
        hit = [False] * n
        hyps = [[[] for _ in range(k)] for _ in range(n)]
        scores = [[0.0] + [-1e9] * (k - 1) for _ in range(n)]
        finished = [[] for _ in range(n)]
        tok = mx.full((B,), self.START, dtype=mx.int32)
        for t in range(max_len):
            if t == cap:
                grow = min(chunk, max_len - cap)
                for kv in selfkv:
                    kv[0] = mx.concatenate([kv[0], mx.zeros((kv[0].shape[0], self.heads, grow, self.d_kv), self.dtype)], axis=2)
                    kv[1] = mx.concatenate([kv[1], mx.zeros((kv[1].shape[0], self.heads, grow, self.d_kv), self.dtype)], axis=2)
                cap += grow
            logits = self.step(tok, t, selfkv, cross, pad_mask, bias_all[:, :, t:t + 1, :cap])
            if k == 1:
                tok = mx.argmax(logits, axis=-1).astype(mx.int32)
                mx.eval(tok, selfkv)
                keep = []
                for slot, (r, v) in enumerate(zip(rows, tok.tolist())):
                    if v == self.EOS:
                        continue
                    out[r].append(v)
                    if len(out[r]) >= limits[r]:
                        hit[r] = True
                        continue
                    keep.append(slot)
                src, live = keep, [rows[s] for s in keep]
            else:
                logits = logits.astype(mx.float32)
                logp = logits - mx.logsumexp(logits, axis=-1, keepdims=True)
                total = logp + mx.array([s for r in rows for s in scores[r]])[:, None]
                V = total.shape[-1]
                total = total.reshape(len(rows), k * V)
                cand = mx.argpartition(-total, kth=2 * k - 1, axis=-1)[:, :2 * k]
                cand_scores = mx.take_along_axis(total, cand, axis=-1)
                mx.eval(cand, cand_scores, selfkv)
                src, toks, live = [], [], []
                for si, (r, cs, cd) in enumerate(zip(rows, cand_scores.tolist(), cand.tolist())):
                    chosen = []
                    for rank, (sc, c) in enumerate(sorted(zip(cs, cd), reverse=True)):
                        b, v = divmod(c, V)
                        if v == self.EOS:
                            if rank < k:
                                finished[r].append((sc / (len(hyps[r][b]) + 1), hyps[r][b]))
                        elif len(chosen) < k:
                            chosen.append((sc, b, v))
                    finished[r] = sorted(finished[r], key=lambda f: -f[0])[:k]
                    done = len(finished[r]) >= k and finished[r][-1][0] >= chosen[0][0] / (t + 1)
                    if not done and t + 1 >= limits[r]:
                        done, hit[r] = True, not finished[r]
                    if done:
                        out[r] = finished[r][0][1] if finished[r] else hyps[r][0]
                        continue
                    live.append(r)
                    src += [si * k + b for _, b, _ in chosen]
                    toks += [v for _, _, v in chosen]
                    hyps[r] = [hyps[r][b] + [v] for _, b, v in chosen]
                    scores[r] = [sc for sc, _, _ in chosen]
                if live:
                    tok = mx.array(toks, dtype=mx.int32)
            if not live:
                break
            if k > 1 or len(live) < len(rows):
                idx = mx.array(src, dtype=mx.int32)
                if k == 1:
                    tok = tok[idx]
                if len(live) < len(rows):
                    pad_mask = pad_mask[idx]
                    cross = [[c[0][idx], c[1][idx]] for c in cross]
                for kv in selfkv:
                    kv[0], kv[1] = kv[0][idx], kv[1][idx]
                mx.eval(cross, selfkv, tok, pad_mask)
            rows = live
        return out, hit

    def tokens(self, text, tag):
        return self.sp.encode(f"{tag} {text}") + [self.EOS]

    def translate(self, texts, tag, batch, beam=1):
        """None for a text whose output ran away (hit its length limit) or came out empty.
        `batch` counts decoder rows: with beam search, batch // beam sentences at a time."""
        batch = max(1, batch // beam)
        encoded = [self.tokens(t, tag) for t in texts]
        order = sorted(range(len(texts)), key=lambda i: len(encoded[i]))
        result = [None] * len(texts)
        budget = batch * 48
        start = 0
        while start < len(order):
            take = []
            while start < len(order) and len(take) < batch and (not take or (len(take) + 1) * len(encoded[order[start]]) <= budget):
                take.append(order[start])
                start += 1
            limits = [min(512, int(len(encoded[i]) * 3) + 16) for i in take]
            got, hit = self.generate([encoded[i] for i in take], limits, beam)
            for i, ids, h in zip(take, got, hit):
                text = self.sp.decode([t for t in ids if t > 2]).strip()
                result[i] = None if h or not text else text
            self.mx.clear_cache()
        return result


def suspicious(source, output):
    """MADLAD's typical slips on very short lines: markup debris from its web training text ("& # 160; Ie",
    "& Ná Sábháil") or a word repeated three times over ("नहीं, नहीं, नहीं.")."""
    if any(c in output and c not in source for c in "&#<>|\\_"):
        return True
    triple = lambda s: re.search(r"\b(\w+)\W+\1\W+\1\b", s.lower()) is not None
    return triple(output) and not triple(source)


def translate_texts(model, texts, tag, o):
    """The model's translations (None = failed). Each line of a text goes on its own, without its surrounding
    whitespace (MADLAD fails on line breaks and trims); suspicious or untranslated (copied) outputs are tried
    again with beam search, then with the first letter lowercased; still suspicious -> None."""
    layout, cores = [], []
    for t in texts:
        lines = []
        for line in t.split("\n"):
            lead, core, trail = trimmed_parts(line)
            if has_words(core):
                lines.append((lead, len(cores), trail))
                cores.append(core)
            else:
                lines.append((line, None, ""))
        layout.append(lines)
    got = model.translate(cores, tag, o.batch, o.beam)
    copied = lambda i, t: t == cores[i] and tag != "<2en>"
    again = [i for i, t in enumerate(got) if t is not None and (suspicious(cores[i], t) or copied(i, t))]
    if again:
        second = model.translate([cores[i] for i in again], tag, o.batch, max(4, o.beam))
        last = []
        for i, t in zip(again, second):
            if t is not None and not suspicious(cores[i], t):
                got[i] = t
            elif suspicious(cores[i], got[i]):
                last.append(i)
        lowered = [i for i in last if cores[i][:1].isupper()]
        third = model.translate([cores[i][0].lower() + cores[i][1:] for i in lowered], tag, o.batch, max(4, o.beam)) if lowered else []
        fixed = {i: t for i, t in zip(lowered, third) if t is not None and not suspicious(cores[i], t)}
        for i in last:
            t = fixed.get(i)
            got[i] = t[0].upper() + t[1:] if t and t[0].islower() else t
    out = []
    for lines in layout:
        if any(k is not None and got[k] is None for _, k, _ in lines):
            out.append(None)
        else:
            out.append("\n".join(lead if k is None else lead + got[k] + trail for lead, k, trail in lines))
    return out


def read_input(path):
    try:
        data = open(path, "rb").read() if path else sys.stdin.buffer.read()
    except OSError as e:
        fail(f"cannot read {path}: {e.strerror}")
    try:
        text = data.decode("utf-8")
    except UnicodeDecodeError:
        fail("input is not UTF-8")
    items = []
    for n, line in enumerate(text.splitlines()):
        if not line.strip():
            continue
        try:
            obj = json.loads(line)
            if not isinstance(obj, dict) or "id" not in obj or not isinstance(obj.get("text"), str):
                raise ValueError
        except ValueError:
            fail(f'line {n + 1}: expected {{"id": n, "text": "..."}}')
        items.append((obj["id"], obj["text"]))
    return items


def write_output(items, texts, path):
    out = "".join(json.dumps({"id": i, "text": t}, ensure_ascii=False, sort_keys=True) + "\n" for (i, _), t in zip(items, texts))
    if path:
        part = path + ".part"
        try:
            with open(part, "w", encoding="utf-8") as f:
                f.write(out)
            os.replace(part, path)
        except OSError as e:
            fail(f"cannot write {path}: {e.strerror}")
    else:
        sys.stdout.write(out)
        sys.stdout.flush()


def load_model():
    model = installed_model()
    if not model:
        fail("MADLAD-400 is not set up on this Mac; run: madlad --setup (about 2.3 GB)", 2)
    return MADLAD(os.path.join(MODELS_DIR, model["name"]))


def run_translate(o):
    started = time.time()
    reason = unsupported_reason()
    if reason:
        fail(reason, 3)
    lang = resolve(o.to, load_languages())
    if not lang:
        fail(f"{o.to} is not one of MADLAD-400's languages (see madlad --list)", 3)
    if not installed_model():
        fail("MADLAD-400 is not set up on this Mac; run: madlad --setup (about 2.3 GB)", 2)
    items = read_input(o.input)

    uniques, weight, index = [], [], {}
    for _, t in items:
        if t in index:
            weight[index[t]] += 1
        else:
            index[t] = len(uniques)
            uniques.append(t)
            weight.append(1)
    result = list(uniques)
    outcome = ["unchanged"] * len(uniques)
    todo = [u for u in range(len(uniques)) if has_words(uniques[u])]
    total = len(items)
    done = total - sum(weight[u] for u in todo)
    note(f"translated {done} of {total}")
    if todo:
        model = load_model()
        tag = lang["tag"]
        chunk = max(o.batch, 4 * o.batch)
        for start in range(0, len(todo), chunk):
            batch = todo[start:start + chunk]
            masks = [masked(uniques[u]) for u in batch]
            got = translate_texts(model, [m[0] for m in masks], tag, o)
            retry = []
            for u, t, (_, table) in zip(batch, got, masks):
                expected = placeholders(uniques[u])
                if t is None:
                    if expected:
                        retry.append(u)
                    else:
                        outcome[u] = "failed"
                    continue
                t = unmasked(t, table)
                if placeholders(t) == expected:
                    result[u], outcome[u] = t, ("intact" if expected else "translated")
                else:
                    fixed = repaired(t, expected)
                    if fixed is not None:
                        result[u], outcome[u] = fixed, "repaired"
                    else:
                        retry.append(u)
            if retry:
                cut = [pieces(uniques[u]) for u in retry]
                fragments = [trimmed_parts(s)[1] for p in cut for s, ph in p if not ph and has_words(s)]
                translated = translate_texts(model, fragments, tag, o)
                f = 0
                for u, p in zip(retry, cut):
                    joined, ok = "", True
                    for s, ph in p:
                        if ph or not has_words(s):
                            joined += s
                            continue
                        lead, _, trail = trimmed_parts(s)
                        if translated[f] is None or placeholders(translated[f]):
                            ok = False
                        else:
                            joined += lead + translated[f] + trail
                        f += 1
                    if ok and placeholders(joined) == placeholders(uniques[u]):
                        result[u], outcome[u] = joined, "split"
                    else:
                        outcome[u] = "english_placeholders"
            done += sum(weight[u] for u in batch)
            note(f"translated {done} of {total}")

    write_output(items, [result[index[t]] for _, t in items], o.output)

    count = {}
    for u, w in enumerate(weight):
        count[outcome[u]] = count.get(outcome[u], 0) + w
    c = lambda k: count.get(k, 0)
    with_ph = c("intact") + c("repaired") + c("split") + c("english_placeholders")
    seconds = time.time() - started
    note(f"summary: {total} texts ({len(uniques)} distinct); translated {c('translated') + c('intact') + c('repaired') + c('split')}; "
         f"unchanged {c('unchanged')} (no words); placeholders in {with_ph}: {c('intact')} intact, {c('repaired')} repaired, "
         f"{c('split')} split and retranslated, {c('english_placeholders')} kept in English; failed {c('failed')} (kept in English); "
         f"{seconds:.1f} s, {total / seconds if seconds > 0 else 0:.1f} texts/s")
    return 0


def run_selftest(o):
    started = time.time()
    model = load_model()
    loaded = time.time()
    got = model.translate(["Good morning, how are you?"], "<2fr>", 1)[0]
    print(f"model loaded in {loaded - started:.1f} s ({'/'.join(map(str, model.bits))}-bit); "
          f"\"Good morning, how are you?\" -> fr \"{got}\" in {time.time() - loaded:.1f} s")
    return 0 if got else 1


def main():
    import signal
    for sig in (signal.SIGTERM, signal.SIGHUP):
        signal.signal(sig, lambda n, f: sys.exit(128 + n))
    o = parse_options(sys.argv[1:])
    if o.mode == "help":
        print(usage)
        return 0
    if o.mode in ("translate", "selftest") and os.path.realpath(sys.prefix) != os.path.realpath(VENV):
        reason = unsupported_reason()
        if reason:
            fail(reason, 3)
        if o.mode == "translate" and not resolve(o.to, load_languages()):
            fail(f"{o.to} is not one of MADLAD-400's languages (see madlad --list)", 3)
        if not installed_model():
            fail("MADLAD-400 is not set up on this Mac; run: madlad --setup (about 2.3 GB)", 2)
        os.execv(VENV_PYTHON, [VENV_PYTHON, "-I", os.path.abspath(__file__), *sys.argv[1:]])
    return {"setup": run_setup, "status": run_status, "list": run_list, "remove": run_remove,
            "translate": run_translate, "selftest": run_selftest}[o.mode](o)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except KeyboardInterrupt:
        sys.exit(130)
    except BrokenPipeError:
        os.dup2(os.open(os.devnull, os.O_WRONLY), sys.stdout.fileno())
        sys.exit(1)
