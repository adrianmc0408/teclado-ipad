"""Versión «escrita en el móvil» de los subtítulos: sin «¿» ni «¡» y con menos comas y puntos.

En los subtítulos pone «Hola, ¿qué tal?», pero en el teclado se escribe «hola que tal», y
el modelo no reconocía ese contexto (tras «hola» sin coma seguía prefiriendo «que»). Se
quitan los signos de algunos mensajes pero se dejan las tildes, para que aprenda que
«hola que tal» también es «qué tal». Sustituye datos/tokens_charla_sub_b.bin (la segunda
copia de los subtítulos) por esta versión.

  - 70 % de los mensajes sin «¿» ni «¡»
  - 50 % sin comas
  - 30 % sin el punto final
"""
import argparse
import os

import numpy as np

from comun import DATOS, EOS, read_vocab, VOCAB


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--entrada", default="tokens_charla_sub.bin")
    ap.add_argument("--salida", default="tokens_charla_sub_b.bin")
    args = ap.parse_args()
    words, _, _ = read_vocab(os.path.join(DATOS, VOCAB))
    st = {w: i for i, w in enumerate(words)}
    t = np.fromfile(os.path.join(DATOS, args.entrada), dtype=np.uint16)
    msg = np.concatenate([[0], np.cumsum(t == EOS)[:-1]])
    n = int(msg[-1]) + 1
    rng = np.random.default_rng(11)
    sin_abre, sin_comas, sin_punto = rng.random(n) < 0.7, rng.random(n) < 0.5, rng.random(n) < 0.3
    fuera = np.zeros(len(t), dtype=bool)
    fuera |= np.isin(t, [st[c] for c in "¿¡" if c in st]) & sin_abre[msg]     # en inglés no hay
    fuera |= (t == st[","]) & sin_comas[msg]
    ultimo = np.zeros(len(t), dtype=bool)
    ultimo[:-1] = t[1:] == EOS
    fuera |= (t == st["."]) & ultimo & sin_punto[msg]
    t[~fuera].tofile(os.path.join(DATOS, args.salida))
    print(f"{n} mensajes; quitados {fuera.sum() / 1e6:.1f} M signos de {len(t) / 1e6:.0f} M tokens")


if __name__ == "__main__":
    main()
