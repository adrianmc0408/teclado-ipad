"""Mide cómo pone el teclado las tildes de los pares ambiguos (que/qué, esta/está, tu/tú...).

Coge frases de validación de gente que pone tildes, quita la tilde a una palabra de un par
ambiguo (como si la hubieras escrito sin ella) y mira qué haría el teclado:

  - al terminarla («al momento»): solo con lo anterior, la regla de `TextEngine.accentFix`
    (la forma con tilde tiene que ser 10 veces más probable);
  - al escribir la siguiente («después»): con la palabra siguiente también, comparando
    P(variante | antes) · P(siguiente | antes, variante) con lo mismo sin tilde.

Cuenta las que arregla, las que estropea (tenía que ir sin tilde y se la pone) y las que
se quedan sin arreglar.

Uso:  python probar_tildes.py [--casos 3000] [--modelo respaldo_v4_tildes]
"""
import argparse
import os
import unicodedata
from collections import Counter, defaultdict

import numpy as np

from comun import DATOS, EOS, FIRST_WORD_ID, read_vocab
from probar import Modelo


def suelta(w):
    w = w.replace("ñ", "\0")
    w = "".join(c for c in unicodedata.normalize("NFD", w) if unicodedata.category(c) != "Mn")
    return w.replace("\0", "n")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--casos", type=int, default=3000)
    ap.add_argument("--modelo", default="respaldo_v4_tildes")
    args = ap.parse_args()
    base = os.path.dirname(os.path.abspath(__file__))
    m = Modelo(os.path.join(base, args.modelo))
    words, freq = m.words, np.array(m.freq, dtype=np.float64)
    uni = freq / freq.sum()
    stoi = m.stoi
    # pares ambiguos: forma sin tilde corriente (al menos 1/10 de la con tilde)
    grupos = defaultdict(list)
    for i in range(FIRST_WORD_ID, len(words)):
        grupos[suelta(words[i])].append(i)
    sin_de = {}          # id con tilde -> id sin tilde
    for k, ids in grupos.items():
        if k in stoi and len(ids) > 1:
            s = stoi[k]
            for v in ids:
                if v != s and uni[s] >= 0.1 * uni[v]:
                    sin_de[v] = s
    variantes = defaultdict(list)
    for v, s in sin_de.items():
        variantes[s].append(v)
    print(f"{len(variantes)} palabras ambiguas: " + ", ".join(
        f"{words[s]}/{'/'.join(words[v] for v in vs)}" for s, vs in
        sorted(variantes.items(), key=lambda x: -uni[x[0]])[:25]) + "...")

    val = np.memmap(os.path.join(DATOS, "tokens_val_tildes.bin"), dtype=np.uint16, mode="r")
    eos = np.flatnonzero(val == EOS)
    rng = np.random.default_rng(3)
    casos = []
    for k in rng.permutation(len(eos) - 1):
        linea = val[eos[k] + 1:eos[k + 1]].astype(np.int64).tolist()
        for j in range(len(linea) - 1):
            t = linea[j]
            s = sin_de.get(t, t if t in variantes else None)
            if s is None or j > 62:
                continue
            casos.append((linea[max(0, j - 62):j], s, t, linea[j + 1]))
        if len(casos) >= args.casos:
            break
    casos = casos[:args.casos]
    print(f"{len(casos)} casos ({sum(c[1] != c[2] for c in casos)} con tilde)\n")

    def lp(ctx):
        lg = m.logits(ctx)
        return lg - (lg.max() + np.log(np.exp(lg - lg.max()).sum()))

    res = []
    for ctx, s, t, sig in casos:
        a = lp(ctx)
        vs = variantes[s]
        best = max(vs, key=lambda v: a[v])
        ahora = a[best] - a[s]                       # log de la ventaja solo con lo anterior
        despues = (a[best] + lp(ctx + [best])[sig]) - (a[s] + lp(ctx + [s])[sig])
        res.append((s, t, best, ahora, despues))

    def cuenta(regla):
        ok = mal = falta = bien_sin = 0
        por = Counter()
        for s, t, best, ahora, despues in res:
            pone = regla(ahora, despues)
            if t != s:                  # tenía tilde
                if pone and best == t:
                    ok += 1
                else:
                    falta += 1
            else:
                if pone:
                    mal += 1
                    por[words[s]] += 1
                else:
                    bien_sin += 1
        n_t = ok + falta
        n_s = mal + bien_sin
        return ok / n_t * 100, falta / n_t * 100, mal / n_s * 100, por.most_common(5)

    L10 = np.log(10)
    reglas = [("solo al momento (×10, lo actual)", lambda a, d: a > L10)]
    for x in (3, 5, 10, 20, 50):
        reglas.append((f"+ después ×{x}", lambda a, d, x=x: a > L10 or d > np.log(x)))
    print(f"{'':36} {'arregla':>8} {'sin arreglar':>13} {'estropea':>9}   (las que más estropea)")
    for nombre, r in reglas:
        ok, falta, mal, por = cuenta(r)
        print(f"{nombre:36} {ok:7.1f} % {falta:11.1f} % {mal:8.2f} %   {', '.join(f'{w} {c}' for w, c in por)}")


if __name__ == "__main__":
    main()
