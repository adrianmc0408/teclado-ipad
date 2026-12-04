"""Busca la mejor fuerza de las zonas dinámicas para cada nivel de precisión del dedo.

Para cada desvío (fracción de tecla) prueba varias fuerzas y núcleos con el simulador
de toques y puntúa: 96 % palabras conocidas + 4 % desconocidas (el vocabulario cubre el
96 % de lo que se escribe; las desconocidas son nombres, jerga...). El resultado se usa en
`TouchModel.zoneParams` del teclado.

Uso:  python ajustar_zonas.py [--palabras 1500] [--modelo respaldo_v2]
"""
import argparse
import os

import numpy as np

from comun import DATOS, read_vocab
from probar import Modelo
from simular_toques import Letras, frases, pliega, resuelve, teclado

FUERZAS = [0.5, 0.75, 1.0, 1.25, 1.5]
NUCLEOS = [(0.22, 0.2), (0.26, 0.24), (0.3, 0.28)]
DESVIOS = [0.18, 0.22, 0.26, 0.30, 0.34, 0.38]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--palabras", type=int, default=1500)
    ap.add_argument("--modelo", default="respaldo_v2")
    args = ap.parse_args()
    rng = np.random.default_rng(11)
    words, _, _ = read_vocab(os.path.join(DATOS, "vocab_es.tsv"))
    letras = Letras(words)
    teclas, _, _ = teclado(True)
    pos = {t.ch: t for t in teclas if not t.especial and not t.fantasma}
    muestras = frases(words, args.palabras, rng)
    m = Modelo(os.path.join(os.path.dirname(os.path.abspath(__file__)), args.modelo))
    # probabilidades de letra de cada posición, conocida y desconocida (se calculan una vez)
    probs = {False: [], True: []}
    for ctx, t in muestras:
        lg = m.logits(ctx)
        pw = np.exp(lg - lg.max())
        pw /= pw.sum()
        p = pliega(words[t])
        probs[False].append([letras.probs(p[:j], pw) for j in range(len(p))])
        pw2 = pw.copy()
        pw2[t] = 0
        probs[True].append([letras.probs(p[:j], pw2) for j in range(len(p))])

    print("desvío  mejor fuerza  núcleo        conocidas  desconocidas  (actual 0,5: conocidas / desconocidas)")
    for sd in DESVIOS:
        toques = []
        for _, t in muestras:
            p = pliega(words[t])
            toques.append([(pos[c].cx + rng.normal(0, sd) * pos[c].w, pos[c].cy + rng.normal(0, sd) * pos[c].h)
                           for c in p])

        def error(fuerza, nucleo, desconocida):
            mal = 0
            for (ctx, t), tq, pr in zip(muestras, toques, probs[desconocida]):
                p = pliega(words[t])
                mal += any(resuelve(teclas, x, y, pr[j], fuerza, nucleo) != p[j] for j, (x, y) in enumerate(tq))
            return mal / len(muestras) * 100

        res = []
        for f in FUERZAS:
            for n in NUCLEOS:
                k, d = error(f, n, False), error(f, n, True)
                res.append((0.96 * k + 0.04 * d, f, n, k, d))
        res.sort()
        _, f, n, k, d = res[0]
        k0, d0 = error(0.5, (0.22, 0.2), False), error(0.5, (0.22, 0.2), True)
        print(f" {sd:.2f}     {f:4.2f}       {n}   {k:6.1f} %    {d:6.1f} %      ({k0:.1f} % / {d0:.1f} %)")


if __name__ == "__main__":
    main()
