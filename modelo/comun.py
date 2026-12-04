"""Piezas compartidas: tokenizador, tokens especiales y formato del fichero exportado.

El teclado (Swift) tiene que reproducir exactamente este tokenizador, así que
se mantiene a propósito muy simple.
"""
import json
import os
import re
import struct

import numpy as np

# Emojis: un dibujo con su selector, tono de piel y uniones (👍🏽, 🤦‍♂️, ❤️‍🔥) o una bandera.
_PICTO = "\U0001F000-\U0001FAFF☀-➿⬀-⯿⌀-⏿←-⇿⤴⤵〰〽㊗㊙"
_MOD = "️\U0001F3FB-\U0001F3FF"
EMOJI_PATRON = (rf"[\U0001F1E6-\U0001F1FF]{{2}}"
                rf"|[{_PICTO}][{_MOD}]*(?:‍[{_PICTO}][{_MOD}]*)*")
_TONOS = {chr(c) for c in range(0x1F3FB, 0x1F400)}

# Palabras (letras Unicode, con apóstrofo o guion interno), números, signos o emojis.
TOKEN_RE = re.compile(
    r"[^\W\d_]+(?:['’\-][^\W\d_]+)*"   # palabra
    r"|\d+(?:[.,:]\d+)*"                # número (12, 3,5, 10:30)
    r"|\.\.\.|…|[.,;:?!¿¡()\"«»“”]"     # signos
    "|" + EMOJI_PATRON                  # emoji
)


def emoji_clave(e):
    """Un emoji sin tono de piel ni selector de variante: «👍🏽» y «👍» son el mismo token."""
    return "".join(c for c in e if c not in _TONOS and c != "️")

# Idioma del modelo: TECLADO_IDIOMA=en entrena el inglés en datos_en/ y salida_en/
# (el español, el de siempre, sigue en datos/ y salida/).
IDIOMA = os.environ.get("TECLADO_IDIOMA", "es")
_BASE = os.path.dirname(os.path.abspath(__file__))
_SUF = "" if IDIOMA == "es" else "_" + IDIOMA
DATOS = os.path.join(_BASE, "datos" + _SUF)
SALIDA = os.path.join(_BASE, "salida" + _SUF)
VOCAB = f"vocab_{IDIOMA}.tsv"
MODELO = f"modelo_{IDIOMA}.bin"

SPECIALS = ["<pad>", "<unk>", "<eos>", "<num>"]
PUNCT = [".", ",", ";", ":", "?", "!", "¿", "¡", "(", ")", '"']
PAD, UNK, EOS, NUM = 0, 1, 2, 3
FIRST_WORD_ID = len(SPECIALS) + len(PUNCT)

_PUNCT_MAP = {"…": ".", "...": ".", "«": '"', "»": '"', "“": '"', "”": '"'}
SENTENCE_END = {".", "?", "!"}


def tokenize(line, emojis=False):
    """Devuelve lista de (token_normalizado, token_original, es_palabra).
    Los emojis solo salen con emojis=True (los corpus de antes se prepararon sin ellos)."""
    out = []
    for m in TOKEN_RE.finditer(line):
        t = m.group(0)
        c = t[0]
        if c.isdigit():
            out.append(("<num>", t, False))
        elif c.isalpha():
            out.append((t.lower().replace("’", "'"), t, True))
        elif t not in _PUNCT_MAP and t not in PUNCT:
            # emoji (los que no están en el vocabulario se quitan al pasarlo a ids)
            if emojis:
                out.append((emoji_clave(t), t, False))
        else:
            p = _PUNCT_MAP.get(t, t)
            out.append((p, p, False))
    return out


# ---------------------------------------------------------------- progreso
_PROGRESO = {}


def progreso(**campos):
    """Actualiza progreso.js, que lee la página progreso.html del navegador."""
    import os
    _PROGRESO.update(campos)
    base = os.path.dirname(os.path.abspath(__file__))
    ruta = os.path.join(base, "progreso.js")
    tmp = ruta + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        f.write("window.PROGRESO = ")
        json.dump(_PROGRESO, f, ensure_ascii=False)
        f.write(";\n")
    for _ in range(5):          # en Windows puede estar abierto un instante
        try:
            os.replace(tmp, ruta)
            break
        except PermissionError:
            import time
            time.sleep(0.2)


# ---------------------------------------------------------------- exportación
MAGIC = b"TKLM"
VERSION = 1


def _align(f, n=16):
    pad = (-f.tell()) % n
    if pad:
        f.write(b"\0" * pad)


def write_model(path, config, tensors):
    """tensors: lista de (nombre, array float32). Las matrices 2D se guardan en
    int8 con una escala float32 por fila; el resto en float32."""
    entries = []
    for name, arr in tensors:
        kind = "q8" if arr.ndim == 2 else "f32"
        entries.append({"name": name, "shape": list(arr.shape), "kind": kind})
    header = json.dumps({"config": config, "tensors": entries},
                        ensure_ascii=False).encode("utf-8")
    with open(path, "wb") as f:
        f.write(MAGIC)
        f.write(struct.pack("<II", VERSION, len(header)))
        f.write(header)
        for name, arr in tensors:
            _align(f)
            arr = np.ascontiguousarray(arr, dtype=np.float32)
            if arr.ndim == 2:
                scale = np.abs(arr).max(axis=1) / 127.0
                scale[scale == 0] = 1.0
                q = np.clip(np.round(arr / scale[:, None]), -127, 127).astype(np.int8)
                f.write(scale.astype("<f4").tobytes())
                _align(f)
                f.write(q.tobytes())
            else:
                f.write(arr.astype("<f4").tobytes())


def read_model(path):
    """Lee el fichero exportado y devuelve (config, dict nombre->float32)."""
    with open(path, "rb") as f:
        data = f.read()
    assert data[:4] == MAGIC, "No es un fichero de modelo del teclado"
    version, hlen = struct.unpack_from("<II", data, 4)
    assert version == VERSION
    header = json.loads(data[12:12 + hlen].decode("utf-8"))
    pos = 12 + hlen
    out = {}
    for e in header["tensors"]:
        shape = e["shape"]
        pos += (-pos) % 16
        if e["kind"] == "q8":
            rows, cols = shape
            scale = np.frombuffer(data, "<f4", rows, pos); pos += 4 * rows
            pos += (-pos) % 16
            q = np.frombuffer(data, np.int8, rows * cols, pos).reshape(rows, cols)
            pos += rows * cols
            out[e["name"]] = q.astype(np.float32) * scale[:, None]
        else:
            n = int(np.prod(shape))
            out[e["name"]] = np.frombuffer(data, "<f4", n, pos).reshape(shape).copy()
            pos += 4 * n
    return header["config"], out


def read_vocab(path):
    """vocab_es.tsv: id<TAB>palabra<TAB>forma_preferida<TAB>frecuencia."""
    words, display, freq = [], [], []
    with open(path, encoding="utf-8") as f:
        next(f)
        for line in f:
            i, w, d, c = line.rstrip("\n").split("\t")
            words.append(w); display.append(d); freq.append(int(c))
    return words, display, freq
