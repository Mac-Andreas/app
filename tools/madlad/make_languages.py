#!/usr/bin/env python3
"""Builds tools/madlad/languages.json: every target-language tag of MADLAD-400
with a BCP 47 code and an English name. Run once by hand (not by MacAndreas):

    python3 -m venv /tmp/l && /tmp/l/bin/pip install sentencepiece babel
    curl -LO https://iso639-3.sil.org/sites/iso639-3/files/downloads/iso-639-3.tab
    /tmp/l/bin/python tools/madlad/make_languages.py spiece.model iso-639-3.tab

The tags are the model's own <2xx> pieces (ids 4-458 of its SentencePiece
vocabulary; past them come bare script and region tags and control tokens).
Names: CLDR through Babel; for languages CLDR has no English name for, the
ISO 639-3 reference name, with CLDR's script and region names appended.
"""
import json
import os
import sys

import sentencepiece
from babel import Locale

NOT_LANGUAGES = {"<2>", "<2zxx_xx_dtynoise>"}
OVERRIDES = {
    "zh": "Chinese (Simplified)",
    "en_xx_simple": "Simple English",
    "az_RU": "Azerbaijani (Russia)",
    "ms_Arab_BN": "Malay (Jawi, Brunei)",
    "ber": "Berber",
    "ber_Latn": "Berber (Latin)",
}
CODES = {"en_xx_simple": "en-x-simple"}


def main(spm_path, iso_path):
    sp = sentencepiece.SentencePieceProcessor(model_file=spm_path)
    iso = {}
    with open(iso_path, encoding="utf-8") as f:
        next(f)
        for line in f:
            cols = line.rstrip("\n").split("\t")
            iso[cols[0]] = cols[6]
            if cols[3]:
                iso.setdefault(cols[3], cols[6])
    en = Locale("en")
    rows = []
    for i in range(4, 459):
        tag = sp.id_to_piece(i)
        if not (tag.startswith("<2") and tag.endswith(">")) or tag in NOT_LANGUAGES:
            continue
        madlad = tag[2:-1]
        parts = madlad.split("_")
        lang, rest = parts[0], parts[1:]
        script = next((p for p in rest if len(p) == 4 and p.istitle()), None)
        region = next((p for p in rest if len(p) == 2 and p.isupper()), None)
        name = OVERRIDES.get(madlad)
        if name is None:
            base = en.languages.get(lang) or iso.get(lang)
            if base is None:
                sys.exit(f"no name for {tag}")
            extra = [en.scripts.get(script, script)] if script else []
            if region:
                extra.append(en.territories.get(region, region))
            base = base.replace(" (individual language)", "")
            if region and not script and en.languages.get(f"{lang}_{region}"):
                name = en.languages[f"{lang}_{region}"]
            else:
                name = f"{base} ({', '.join(extra)})" if extra else base
        code = CODES.get(madlad, madlad.replace("_", "-"))
        rows.append({"code": code, "tag": tag, "name": name})
    codes = [r["code"] for r in rows]
    assert len(codes) == len(set(codes)), "duplicate codes"
    out = os.path.join(os.path.dirname(os.path.abspath(__file__)), "languages.json")
    with open(out, "w", encoding="utf-8") as f:
        f.write("[\n" + ",\n".join(json.dumps(r, ensure_ascii=False) for r in rows) + "\n]\n")
    print(f"{len(rows)} languages -> {out}")


if __name__ == "__main__":
    main(*sys.argv[1:3])
