"""Deja solo las frases de gente que pone tildes, para reajustar el modelo.

En la web mucha gente escribe sin tildes («hola que tal estas»), y el modelo lo aprende:
tras «hola» le parece mucho más probable «que» que «qué». Reentrenando un rato solo con
las frases que llevan alguna tilde o eñe aprende cómo se escribe bien, y la autocorrección
del teclado (que pone la tilde cuando la forma con ella es más probable) funciona.

Uso:  python filtrar_tildes.py
      python entrenar.py --seguir --corpus tildes --dim 384 --capas 6 --cabezas 6 --lr 3e-4 --minutos 30

Genera datos/tokens_tildes.bin y datos/tokens_val_tildes.bin.
"""
import os

import numpy as np

from comun import DATOS, EOS, VOCAB, read_vocab

MARCAS = set("áéíóúüñ")


def filtra(nombres, salida, marca):
    total = quedan = 0
    with open(os.path.join(DATOS, salida), "wb") as out:
        for n in nombres:
            t = np.memmap(os.path.join(DATOS, n), dtype=np.uint16, mode="r")
            paso = 20_000_000
            ini = 0
            while ini < len(t):
                fin = min(ini + paso, len(t))
                if fin < len(t):      # cortar en un fin de línea
                    e = np.flatnonzero(t[fin:fin + 100000] == EOS)
                    fin = fin + int(e[0]) + 1 if len(e) else fin
                c = np.asarray(t[ini:fin])
                ini = fin
                linea = np.concatenate([[0], np.cumsum(c == EOS)[:-1]])
                ok = np.zeros(int(linea[-1]) + 1, dtype=bool)
                np.logical_or.at(ok, linea, marca[c])
                sel = ok[linea]
                out.write(c[sel].tobytes())
                total += len(c)
                quedan += int(sel.sum())
    print(f"{salida}: {quedan/1e6:.0f} M de {total/1e6:.0f} M tokens ({quedan/total*100:.0f} %)")


def main():
    words, _, _ = read_vocab(os.path.join(DATOS, VOCAB))
    marca = np.array([any(c in MARCAS for c in w) for w in words], dtype=bool)
    train = sorted(f for f in os.listdir(DATOS) if f.startswith("tokens_train") and f.endswith(".bin"))
    filtra(train, "tokens_tildes.bin", marca)
    filtra(["tokens_val.bin"], "tokens_val_tildes.bin", marca)


if __name__ == "__main__":
    main()
