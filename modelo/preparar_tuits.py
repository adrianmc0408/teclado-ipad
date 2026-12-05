"""Tuits con emojis para que el modelo aprenda a sugerirlos.

Datos: unos ficheros del corpus `pysentimiento/spanish-tweets` de Hugging Face (tuits de 2019,
casi todos en español), en datos/tuits/*.parquet. En inglés (TECLADO_IDIOMA=en), 4 de los 41 de
`enryu43/twitter100m_tweets` (88 M tuits, casi todos en inglés) en datos_en/tuits/.

1. Limpia cada tuit: fuera retuits, menciones, enlaces y etiquetas (#...).
2. Se queda con los que están en español (el 85 % de sus palabras en el vocabulario, 3 o más
   palabras) y llevan algún emoji: el resto ya lo tiene el modelo de los otros corpus, y así
   entra menos jerga de Twitter.
3. Elige los emojis del vocabulario: los más usados (hasta --emojis, con --min usos o más),
   sin tono de piel (👍🏽 = 👍; el teclado pone el tono que elijas).
4. Añade esos emojis al final del vocabulario (datos/vocab_es.tsv; el de antes se guarda
   como vocab_es_sin_emojis.tsv): los ids de las palabras no cambian, así que los corpus
   de antes siguen valiendo.
5. Escribe datos/tokens_charla_tuits.bin (entra con --corpus charla; otro nombre con --salida,
   p. ej. tokens_train_tuits.bin en inglés, que entra sin --corpus) y tokens_val_tuits.bin.

Después: ampliar_vocab_emojis.py y entrenar.py (ver RESUMEN).

Uso:  python preparar_tuits.py [--emojis 400] [--min 300] [--salida tokens_charla_tuits.bin]
"""
import argparse
import glob
import html
import os
import re
from collections import Counter
from multiprocessing import Pool

import numpy as np
import pyarrow.parquet as pq

from comun import DATOS, EOS, IDIOMA, NUM, UNK, VOCAB, read_vocab, tokenize

URL = re.compile(r"https?://\S+|www\.\S+")
MENCION = re.compile(r"@\w+")
ETIQUETA = re.compile(r"#\w+")
BASE = os.path.dirname(os.path.abspath(__file__))
SIN = os.path.join(DATOS, f"vocab_{IDIOMA}_sin_emojis.tsv")

_stoi = None
_palabras = None


def _init(vocab_path):
    global _stoi, _palabras
    words, _, _ = read_vocab(vocab_path)
    _stoi = {w: i for i, w in enumerate(words)}
    _palabras = set(words)


def limpiar(t):
    if not t or t.startswith("RT @"):
        return None
    t = html.unescape(t)
    t = URL.sub(" ", t)
    t = MENCION.sub(" ", t)
    t = ETIQUETA.sub(" ", t)
    t = " ".join(t.split())
    return t or None


def tokens_es(t):
    """Tokens del tuit si está en español y tiene emojis; si no, None."""
    t = limpiar(t)
    if t is None:
        return None
    toks = tokenize(t, emojis=True)
    pal = [n for n, _, es in toks if es]
    if len(pal) < 3 or sum(p in _palabras for p in pal) < 0.85 * len(pal):
        return None
    if not any(not es and n not in _stoi and n != "<num>" for n, _, es in toks):
        return None     # sin emojis
    return toks


def contar(textos):
    c = Counter()
    for t in textos:
        toks = tokens_es(t)
        if toks:
            c.update(n for n, _, es in toks if not es and n not in _stoi and n != "<num>")
    return c


def a_ids(args):
    textos, emojis = args
    eids = set(emojis.values())
    out = []
    n = 0
    for t in textos:
        toks = tokens_es(t)
        if not toks:
            continue
        ids, prev, rep = [], None, 0
        for norm, _, es in toks:
            if norm == "<num>":
                i = NUM
            elif norm in emojis:
                i = emojis[norm]
            else:
                i = _stoi.get(norm)
                if i is None:
                    if not es:
                        continue        # emoji que no está en el vocabulario: fuera
                    i = UNK
            rep = rep + 1 if i == prev else 0
            if i in eids and rep >= 2:
                continue                # 😂😂😂😂 → 😂😂
            ids.append(i)
            prev = i
        if any(i in eids for i in ids):
            out.extend(ids)
            out.append(EOS)
            n += 1
    return np.array(out, dtype=np.uint16), n


def lotes(ficheros, tam=20000):
    for f in ficheros:
        pf = pq.ParquetFile(f)
        col = "text" if "text" in pf.schema_arrow.names else "tweet"
        for b in pf.iter_batches(batch_size=tam, columns=[col]):
            yield b.column(0).to_pylist()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--emojis", type=int, default=400)
    ap.add_argument("--min", type=int, default=300)
    ap.add_argument("--salida", default="tokens_charla_tuits.bin")
    args = ap.parse_args()
    ficheros = sorted(glob.glob(os.path.join(DATOS, "tuits", "*.parquet")))
    print(f"{len(ficheros)} ficheros de tuits", flush=True)

    vocab = os.path.join(DATOS, VOCAB)
    if not os.path.exists(SIN):
        os.replace(vocab, SIN)          # el vocabulario de siempre, sin emojis
    words, display, freq = read_vocab(SIN)

    # emojis que sabe dibujar el panel (la forma con su selector, para enseñarla)
    bases = {}
    for l in open(os.path.join(BASE, "..", "Keyboard", "Resources", "emojis.tsv"), encoding="utf-8"):
        if l.startswith("@") or not l.strip():
            continue
        e = l.split("\t")[0]
        bases["".join(c for c in e if c != "️")] = e

    hilos = max(2, (os.cpu_count() or 4) - 2)
    with Pool(hilos, initializer=_init, initargs=(SIN,)) as pool:
        # 1) qué emojis se usan (con el primer fichero basta)
        cuenta = Counter()
        for c in pool.imap_unordered(contar, lotes(ficheros[:1])):
            cuenta.update(c)
        elegidos = [(e, n) for e, n in cuenta.most_common() if e in bases and n >= args.min][:args.emojis]
        print(f"{len(cuenta)} emojis distintos; {len(elegidos)} al vocabulario "
              f"(cubren el {sum(n for _, n in elegidos) / max(1, sum(cuenta.values())) * 100:.1f} % de los usos)")
        print(" ".join(e for e, _ in elegidos[:60]), flush=True)

        with open(vocab, "w", encoding="utf-8", newline="\n") as f:
            f.write("id\tpalabra\tforma\tfrecuencia\n")
            for i, (w, d, c) in enumerate(zip(words, display, freq)):
                f.write(f"{i}\t{w}\t{d}\t{c}\n")
            for k, (e, n) in enumerate(elegidos):
                f.write(f"{len(words) + k}\t{e}\t{bases[e]}\t{n}\n")
        emojis = {e: len(words) + k for k, (e, _) in enumerate(elegidos)}

        # 2) todos los tuits a ids
        tr = open(os.path.join(DATOS, args.salida), "wb")
        va = open(os.path.join(DATOS, "tokens_val_tuits.bin"), "wb")
        total = toks = 0
        for k, (arr, n) in enumerate(pool.imap(a_ids, ((t, emojis) for t in lotes(ficheros)))):
            (va if k % 100 == 0 else tr).write(arr.tobytes())
            total += n
            toks += len(arr)
            if k % 50 == 0:
                print(f"  {k * 20000 / 1e6:.1f} M tuits leídos, {total / 1e6:.2f} M útiles, {toks / 1e6:.0f} M tokens", flush=True)
        tr.close()
        va.close()
    print(f"Listo: {total / 1e6:.2f} M tuits, {toks / 1e6:.0f} M tokens. Vocabulario: {len(words) + len(elegidos)}")


if __name__ == "__main__":
    main()
