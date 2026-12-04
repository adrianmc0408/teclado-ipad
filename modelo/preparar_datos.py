"""Paso 1: descarga texto en español, construye el vocabulario y codifica el corpus.

Uso:  python preparar_datos.py [--palabras 200000000] [--vocab 32000]
      python preparar_datos.py --texto mi_corpus.txt   (usar un .txt propio)

Genera en datos/:
  tokens_train.bin, tokens_val.bin  (uint16)
  vocab_es.tsv                      (id, palabra, forma preferida, frecuencia)
"""
import argparse
import os
import sys
import time
from array import array
from collections import Counter

from comun import (DATOS, EOS, FIRST_WORD_ID, IDIOMA, NUM, PUNCT, SENTENCE_END,
                   SPECIALS, UNK, VOCAB, progreso, tokenize)


def _es_espana(url):
    from urllib.parse import urlparse
    try:
        host = urlparse(url or "").hostname or ""
    except ValueError:
        return False
    return host.endswith(".es") or host.endswith(".cat") or host.endswith(".eus") or host.endswith(".gal")


def iter_hf_text(max_chars, otros):
    """Texto web en español (FineWeb-2) y, si falla, la Wikipedia en español.

    FineWeb-2 mezcla el español de todos los países. Se quedan todas las páginas
    de dominios españoles (.es, .cat, .eus, .gal) y solo una fracción `otros`
    del resto, para que el modelo hable como en España (vosotros, móvil, coche...).
    """
    import random
    from datasets import load_dataset
    rnd = random.Random(1234)
    vistos = {"es": 0, "otros": 0}
    fuentes = [
        ("HuggingFaceFW/fineweb-2", "spa_Latn"),
        ("wikimedia/wikipedia", "20231101.es"),
    ]
    for repo, cfg in fuentes:
        try:
            ds = load_dataset(repo, name=cfg, split="train", streaming=True)
            print(f"Descargando de {repo} ({cfg})...")
            progreso(fase="datos", fuente=f"{repo} ({cfg})")
            total = 0
            for row in ds:
                if "url" in row:
                    if _es_espana(row["url"]):
                        vistos["es"] += 1
                    elif rnd.random() < otros:
                        vistos["otros"] += 1
                    else:
                        continue
                    n = vistos["es"] + vistos["otros"]
                    if n % 20000 == 0:
                        progreso(espana_pct=round(vistos["es"] / n * 100))
                t = row["text"]
                total += len(t)
                yield t
                if total >= max_chars:
                    return
            return
        except Exception as e:  # noqa: BLE001
            print(f"  No se pudo usar {repo}: {e}", file=sys.stderr)
    raise SystemExit("No se pudo descargar ningún corpus. Prueba con --texto.")


def iter_hf_text_en(max_chars):
    """Texto web en inglés (FineWeb, muestra de 10 B) y, si falla, la Wikipedia en inglés."""
    from datasets import load_dataset
    for repo, cfg in [("HuggingFaceFW/fineweb", "sample-10BT"), ("wikimedia/wikipedia", "20231101.en")]:
        try:
            ds = load_dataset(repo, name=cfg, split="train", streaming=True)
            print(f"Descargando de {repo} ({cfg})...")
            progreso(fase="datos", fuente=f"{repo} ({cfg})")
            total = 0
            for row in ds:
                t = row["text"]
                total += len(t)
                yield t
                if total >= max_chars:
                    return
            return
        except Exception as e:  # noqa: BLE001
            print(f"  No se pudo usar {repo}: {e}", file=sys.stderr)
    raise SystemExit("No se pudo descargar ningún corpus. Prueba con --texto.")


def iter_file_text(path):
    with open(path, encoding="utf-8", errors="ignore") as f:
        buf = []
        for line in f:
            buf.append(line)
            if len(buf) >= 200:
                yield "".join(buf); buf = []
        if buf:
            yield "".join(buf)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--palabras", type=int, default=150_000_000,
                    help="tokens aproximados a descargar")
    ap.add_argument("--vocab", type=int, default=32000)
    ap.add_argument("--texto", help="usar este .txt en vez de descargar")
    ap.add_argument("--otros", type=float, default=0.2,
                    help="fracción de páginas no españolas que se usan (0-1)")
    args = ap.parse_args()
    os.makedirs(DATOS, exist_ok=True)

    # ---------------- pasada 1: tokenizar, contar y guardar tokens normalizados
    tmp = os.path.join(DATOS, "_tokens.txt")
    total, mid, cap, upper = Counter(), Counter(), Counter(), Counter()
    ntok = 0
    next_report = 5_000_000
    t0 = time.time()
    progreso(fase="datos", datos_hecho=0, datos_total=args.palabras, datos_min=0)
    if args.texto:
        src = iter_file_text(args.texto)
    elif IDIOMA == "en":
        src = iter_hf_text_en(args.palabras * 7)
    else:
        src = iter_hf_text(args.palabras * 7, args.otros)
    with open(tmp, "w", encoding="utf-8") as out:
        for doc in src:
            for line in doc.split("\n"):
                toks = tokenize(line)
                if len(toks) < 3:
                    continue
                norm = []
                prev = "."
                for n, orig, is_word in toks:
                    norm.append(n)
                    if is_word:
                        total[n] += 1
                        if prev not in SENTENCE_END and prev not in ("¿", "¡", '"'):
                            mid[n] += 1
                            if len(orig) > 1 and orig.isupper():
                                upper[n] += 1
                            elif orig[0].isupper():
                                cap[n] += 1
                    prev = n
                out.write(" ".join(norm)); out.write("\n")
                ntok += len(toks) + 1
            if ntok >= args.palabras:
                break
            if len(total) > 6_000_000:  # poda para no agotar la RAM
                for c in (total, mid, cap, upper):
                    for k in [k for k, v in c.items() if v < 3]:
                        del c[k]
            if ntok >= next_report:
                next_report += 5_000_000
                el = time.time() - t0
                print(f"  {ntok/1e6:6.1f} M de {args.palabras/1e6:.0f} M tokens"
                      f"  ({el/60:.1f} min)", flush=True)
                progreso(fase="datos", datos_hecho=ntok, datos_total=args.palabras,
                         datos_min=round(el / 60, 1))
    print(f"Pasada 1 terminada: {ntok/1e6:.1f} M tokens, {len(total)} palabras distintas")

    # ---------------- vocabulario
    n_words = args.vocab - FIRST_WORD_ID
    top = [w for w, c in total.most_common(n_words) if c >= 3]
    itos = SPECIALS + PUNCT + top
    stoi = {w: i for i, w in enumerate(itos)}
    with open(os.path.join(DATOS, VOCAB), "w", encoding="utf-8") as f:
        f.write("id\tpalabra\tforma\tfrecuencia\n")
        for i, w in enumerate(itos):
            c = total.get(w, 0)
            forma = w
            m = mid.get(w, 0)
            if m >= 5:
                if upper.get(w, 0) / m > 0.6:
                    forma = w.upper()
                elif cap.get(w, 0) / m > 0.6:
                    forma = w[:1].upper() + w[1:]
            f.write(f"{i}\t{w}\t{forma}\t{c}\n")
    print(f"Vocabulario: {len(itos)} entradas "
          f"(cubre {sum(total[w] for w in top)/max(1,sum(total.values()))*100:.1f}% de las palabras)")

    # ---------------- pasada 2: codificar a ids
    progreso(fase="codificando")
    train = open(os.path.join(DATOS, "tokens_train.bin"), "wb")
    val = open(os.path.join(DATOS, "tokens_val.bin"), "wb")
    n_lines = 0
    with open(tmp, encoding="utf-8") as f:
        for line in f:
            ids = array("H", (stoi.get(t, NUM if t == "<num>" else UNK) for t in line.split()))
            ids.append(EOS)
            (val if n_lines % 200 == 0 else train).write(ids.tobytes())
            n_lines += 1
    train.close(); val.close()
    os.remove(tmp)
    print("Datos listos en", DATOS)
    progreso(fase="datos_listos", datos_hecho=ntok, datos_total=ntok)


if __name__ == "__main__":
    main()
