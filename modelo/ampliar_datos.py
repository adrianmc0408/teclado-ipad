"""Añade más texto al corpus SIN cambiar el vocabulario, para seguir entrenando el mismo modelo.

Uso:  python ampliar_datos.py [--palabras 300000000] [--procesos 8]

Lee FineWeb-2 (español) empezando por el FINAL del dataset, así no repite las páginas
que preparar_datos.py leyó desde el principio. Aplica el mismo filtro (todas las páginas
.es/.cat/.eus/.gal y una fracción del resto) y codifica con datos/vocab_es.tsv.

Genera datos/tokens_train_2.bin (y tokens_val_2.bin, que no se usa para medir: la
validación sigue siendo tokens_val.bin para poder comparar con entrenamientos anteriores).
entrenar.py usa automáticamente todos los datos/tokens_train*.bin.
Se puede interrumpir y volver a lanzar: los trozos ya hechos (datos/nuevos/) no se repiten.
"""
import argparse
import os
import random
import time
from array import array
from multiprocessing import Pool

from comun import EOS, NUM, UNK, read_vocab, tokenize
from preparar_datos import _es_espana

DATOS = os.path.join(os.path.dirname(os.path.abspath(__file__)), "datos")
NUEVOS = os.path.join(DATOS, "nuevos")
REPO = "HuggingFaceFW/fineweb-2"

_stoi = None


def _init():
    global _stoi
    words, _, _ = read_vocab(os.path.join(DATOS, "vocab_es.tsv"))
    _stoi = {w: i for i, w in enumerate(words)}


def trabajo(tarea):
    """Codifica un grupo de filas de un parquet. Devuelve (nombre, tokens)."""
    ruta, rg, nombre, otros = tarea
    final = os.path.join(NUEVOS, nombre + ".bin")
    if os.path.exists(final):
        return nombre, os.path.getsize(final) // 2
    import pyarrow.parquet as pq
    rnd = random.Random(nombre)
    tabla = pq.ParquetFile(ruta).read_row_group(rg, columns=["text", "url"])
    train, val = array("H"), array("H")
    n_lines = 0
    for text, url in zip(tabla.column("text").to_pylist(), tabla.column("url").to_pylist()):
        if not _es_espana(url) and rnd.random() >= otros:
            continue
        for line in text.split("\n"):
            toks = tokenize(line)
            if len(toks) < 3:
                continue
            dest = val if n_lines % 200 == 0 else train
            dest.extend(_stoi.get(n, NUM if n == "<num>" else UNK) for n, _, _ in toks)
            dest.append(EOS)
            n_lines += 1
    with open(final + ".tmp", "wb") as f:
        f.write(train.tobytes())
    with open(final + ".val", "wb") as f:
        f.write(val.tobytes())
    os.replace(final + ".tmp", final)
    return nombre, len(train)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--palabras", type=int, default=300_000_000, help="tokens nuevos a reunir")
    ap.add_argument("--procesos", type=int, default=8)
    ap.add_argument("--otros", type=float, default=0.2,
                    help="fracción de páginas no españolas que se usan (igual que preparar_datos.py)")
    ap.add_argument("--solo-unir", action="store_true",
                    help="no descargar más: unir lo que ya hay en datos/nuevos/")
    args = ap.parse_args()
    os.makedirs(NUEVOS, exist_ok=True)
    if not args.solo_unir:
        descargar(args)
    unir()


def descargar(args):
    import pyarrow.parquet as pq
    from huggingface_hub import HfApi, hf_hub_download
    shards = sorted(f for f in HfApi().list_repo_files(REPO, repo_type="dataset")
                    if f.startswith("data/spa_Latn/train/"))[::-1]   # desde el final

    total, t0 = 0, time.time()
    with Pool(args.procesos, initializer=_init) as pool:
        for shard in shards:
            base = os.path.basename(shard).removesuffix(".parquet")
            print(f"Descargando {shard}...", flush=True)
            ruta = hf_hub_download(REPO, shard, repo_type="dataset")
            n_rg = pq.ParquetFile(ruta).num_row_groups
            tareas = [(ruta, rg, f"{base}_{rg:04d}", args.otros) for rg in range(n_rg)]
            for i, (nombre, n) in enumerate(pool.imap_unordered(trabajo, tareas), 1):
                total += n
                if i % 20 == 0 or i == n_rg:
                    print(f"  {shard}: grupo {i}/{n_rg}. Llevamos {total/1e6:.1f} M de "
                          f"{args.palabras/1e6:.0f} M tokens ({(time.time()-t0)/60:.1f} min)",
                          flush=True)
                if total >= args.palabras:
                    break
            if total >= args.palabras:
                pool.terminate()      # sin esperar a los grupos que quedaban en marcha
                break
            try:                      # el parquet ya no hace falta (5 GB cada uno)
                os.remove(os.path.realpath(ruta))
            except OSError:
                pass


def unir():
    """Une los trozos en un solo fichero; se escribe aparte y se renombra al final para
    que entrenar.py nunca vea un fichero a medias."""
    t0 = time.time()
    partes = sorted(f for f in os.listdir(NUEVOS) if f.endswith(".bin"))
    for sufijo, salida in ((".bin", "tokens_train_2.bin"), (".bin.val", "tokens_val_2.bin")):
        tmp = os.path.join(DATOS, salida + ".tmp")
        with open(tmp, "wb") as out:
            for p in partes:
                with open(os.path.join(NUEVOS, p.removesuffix(".bin") + sufijo), "rb") as f:
                    out.write(f.read())
        os.replace(tmp, os.path.join(DATOS, salida))
    mb = os.path.getsize(os.path.join(DATOS, "tokens_train_2.bin")) / 1e6
    print(f"Listo: datos/tokens_train_2.bin ({mb/2:.0f} M tokens) en {(time.time()-t0)/60:.1f} min")


if __name__ == "__main__":
    main()
