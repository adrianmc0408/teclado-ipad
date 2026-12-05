"""Prepara subtítulos de películas y series para que el modelo aprenda a escribir como en un chat.

El corpus web casi no tiene conversación, y la poca que hay va sin tildes («hola que tal»),
así que el modelo no las pone en saludos y preguntas. Los subtítulos son diálogo escrito con
cuidado («¿Qué tal?», «¿Cómo estás?»).

Fuente buena: bajar_subtitulos.py (OpenSubtitles 2024 de OPUS, solo 2012–2023, una versión por
título), y luego  python preparar_subtitulos.py --entrada datos/subtitulos/es_actual.txt
El fichero monolingüe de abajo no tiene fechas y empieza por las películas antiguas:
OpenSubtitles 2018 de OPUS (Universidad de Helsinki), monolingüe español:
  https://object.pouta.csc.fi/OPUS-OpenSubtitles/v2018/mono/es.txt.gz  (2,2 GB)
Basta el principio:  curl -r 0-314572799 -o datos/subtitulos/es_parcial.txt.gz <url>
                     gzip -dc datos/subtitulos/es_parcial.txt.gz > datos/subtitulos/es_parcial.txt
(gzip se queja del final cortado; lo de antes sale bien).

Qué hace:
  - Quita el guion de diálogo, las acotaciones («[Vero]», «(risas)»), los rótulos en
    mayúsculas y las líneas sin letras.
  - Tira los tramos de subtítulos escritos sin tildes: en bloques de 400 líneas cuenta las
    palabras que casi siempre son una falta («tambien», «despues», «informacion», «¿que»...)
    y descarta el bloque si hay 3 o más.
  - Junta de 1 a 4 líneas seguidas en una, como un mensaje de chat de varias frases.
  - Codifica con el vocabulario de siempre (datos/vocab_es.tsv).

Genera datos/tokens_charla_sub.bin y datos/tokens_val_charla.bin, y copia
datos/tokens_tildes.bin a datos/tokens_charla_web.bin para que el reajuste mezcle los dos y
no olvide el castellano escrito:
  python entrenar.py --seguir --corpus charla --dim 384 --capas 6 --cabezas 6 --lr 3e-4 --minutos 30
"""
import argparse
import os
import random
import re
import shutil
import unicodedata
from array import array

import numpy as np

from comun import DATOS, EOS, FIRST_WORD_ID, IDIOMA, NUM, UNK, VOCAB, read_vocab, tokenize

# en inglés (TECLADO_IDIOMA=en): datos_en/subtitulos/en_actual.txt de bajar_subtitulos.py, sin el
# filtro de tildes, y --salida tokens_train_sub.bin para que entre en el entrenamiento normal
ENTRADA = os.path.join(DATOS, "subtitulos", "es_parcial.txt" if IDIOMA == "es" else f"{IDIOMA}_actual.txt")
ACOTACION = re.compile(r"\[[^\]]*\]|\([^)]*\)|♪")
INTERROGATIVOS = {"que", "como", "donde", "cuando", "quien", "quienes", "cual", "cuales", "cuanto", "cuantos"}


def suelta(w):
    w = w.replace("ñ", "\0")
    w = "".join(c for c in unicodedata.normalize("NFD", w) if unicodedata.category(c) != "Mn")
    return w.replace("\0", "n")


def descuidos(words, freq):
    """Palabras sin tilde que casi siempre son una falta: la forma con tilde es 20 veces más
    frecuente («tambien», «despues»), y las acabadas en -cion/-sion."""
    st = {w: i for i, w in enumerate(words)}
    out = set()
    for i in range(FIRST_WORD_ID, len(words)):
        w = words[i]
        s = suelta(w)
        if s != w and s in st and freq[i] > 20 * freq[st[s]] and "ñ" not in w:
            out.add(s)
        if w.endswith(("cion", "sion")) and len(w) > 5:
            out.add(w)
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--entrada", default=ENTRADA,
                    help="texto, una frase por línea (bajar_subtitulos.py deja datos/subtitulos/es_actual.txt)")
    ap.add_argument("--salida", default="tokens_charla_sub.bin")
    args = ap.parse_args()
    words, _, freq = read_vocab(os.path.join(DATOS, VOCAB))
    freq = np.array(freq, dtype=np.float64)
    stoi = {w: i for i, w in enumerate(words)}
    malas = descuidos(words, freq) if IDIOMA == "es" else set()
    print(f"{len(malas)} palabras que delatan subtítulos sin tildes")
    rnd = random.Random(7)
    train, val = array("H"), array("H")
    bloques = tirados = 0
    n_msg = 0

    def guarda(bloque):
        nonlocal n_msg
        k = 0
        while k < len(bloque):
            g = rnd.randint(1, 4)
            toks = [t for linea in bloque[k:k + g] for t in linea]
            k += g
            if len(toks) < 2:
                continue
            dest = val if n_msg % 200 == 0 else train
            dest.extend(stoi.get(n, NUM if n == "<num>" else UNK) for n, _, _ in toks)
            dest.append(EOS)
            n_msg += 1

    bloque, malas_bloque = [], 0
    with open(args.entrada, encoding="utf-8", errors="replace") as f:
        for linea in f:
            # quién habla o qué suena: «[Vero]», «(risas)»; y los rótulos en mayúsculas
            linea = ACOTACION.sub(" ", linea).strip().lstrip("-–—, ").strip()
            if not any(c.isalpha() for c in linea) or linea.isupper():
                continue
            toks = tokenize(linea)
            ant = None
            for n, _, _ in toks:
                if n in malas or (ant == "¿" and n in INTERROGATIVOS):
                    malas_bloque += 1
                ant = n
            bloque.append(toks)
            if len(bloque) == 400:
                bloques += 1
                if malas_bloque >= 3:
                    tirados += 1
                else:
                    guarda(bloque)
                bloque, malas_bloque = [], 0
                if bloques % 10000 == 0:
                    print(f"  {bloques * 400 / 1e6:.0f} M líneas, {len(train) / 1e6:.0f} M tokens, "
                          f"tirados {tirados / bloques * 100:.0f} % de los bloques", flush=True)
    if bloque and malas_bloque < 3:
        guarda(bloque)
    with open(os.path.join(DATOS, args.salida), "wb") as f:
        f.write(train.tobytes())
    with open(os.path.join(DATOS, "tokens_val_charla.bin"), "wb") as f:
        f.write(val.tobytes())
    print(f"Subtítulos: {len(train) / 1e6:.0f} M tokens de entrenamiento, {len(val) / 1e6:.1f} M de validación; "
          f"tirados {tirados} de {bloques} bloques por ir sin tildes")
    web = os.path.join(DATOS, "tokens_charla_web.bin")
    if IDIOMA == "es" and not os.path.exists(web):
        shutil.copyfile(os.path.join(DATOS, "tokens_tildes.bin"), web)
        print("Copiado tokens_tildes.bin a tokens_charla_web.bin")


if __name__ == "__main__":
    main()
