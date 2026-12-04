"""Mide si conviene corregir la palabra anterior cuando ya se sabe la siguiente.

Caso que la autocorrección normal no puede ver: la errata da otra palabra que existe
(«la cada es grande», «que te pada»). Al terminar «cada» no hay nada raro; al escribir
«es» el modelo ya ve que «casa» encaja mucho mejor.

Regla probada (igual que la de las tildes en `TextEngine.previousAccentFix`): para la
palabra anterior w, las candidatas son las palabras que salen cambiando UNA letra por una
tecla vecina; se compara P(v | antes) · P(siguiente | antes, v) con lo mismo para w y se
cambia si es X veces más probable.

  - arregla: frases de validación en las que se mete una errata de tecla vecina que da otra
    palabra del vocabulario; cuenta cuántas veces se vuelve a la buena.
  - estropea: las mismas frases sin tocar; cuenta cuántas palabras buenas cambiaría.

Uso:  python probar_erratas.py [--casos 3000] [--modelo respaldo_v6_movil] [--val tokens_val_movil.bin]
"""
import argparse
import os
from collections import Counter

import numpy as np
import torch

from comun import DATOS, EOS, FIRST_WORD_ID
from entrenar import TecladoLM
from probar_tildes import suelta

FILAS = ["qwertyuiop", "asdfghjklñ", "zxcvbnm"]
DESPL = [0.0, 0.35, 0.85]          # sangría de cada fila en teclas (iPad)


def vecinas():
    pos = {}
    for r, fila in enumerate(FILAS):
        for i, c in enumerate(fila):
            pos[c] = (i + DESPL[r], r)
    out = {}
    for a, (xa, ya) in pos.items():
        out[a] = [b for b, (xb, yb) in pos.items()
                  if b != a and abs(ya - yb) <= 1 and abs(xa - xb) <= (1.1 if ya == yb else 0.9)]
    return out


VEC = vecinas()


def candidatas(w, stoi):
    """Palabras del vocabulario que salen cambiando una letra de w por una vecina."""
    out = set()
    for i, c in enumerate(w):
        base = suelta(c) if c != "ñ" else c
        for n in VEC.get(base, []):
            v = w[:i] + n + w[i + 1:]
            if v in stoi:
                out.add(stoi[v])
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--casos", type=int, default=3000)
    ap.add_argument("--modelo", default="respaldo_v6_movil")
    ap.add_argument("--val", default="tokens_val_movil.bin")
    args = ap.parse_args()
    base = os.path.dirname(os.path.abspath(__file__))
    st = torch.load(os.path.join(base, args.modelo, "checkpoint.pt"), map_location="cuda")
    c = st["cfg"]
    model = TecladoLM(c["vocab"], c["dim"], c["layers"], c["heads"], c["ctx"]).cuda()
    model.load_state_dict(st["model"])
    model.eval()
    from comun import read_vocab
    words, _, _ = read_vocab(os.path.join(base, args.modelo, "vocab_es.tsv"))
    stoi = {w: i for i, w in enumerate(words)}
    ctxmax = c["ctx"] - 2

    @torch.no_grad()
    def puntua(ctx, cands, sig):
        """log P(v | ctx) + log P(sig | ctx, v) para cada v, en una pasada."""
        seqs = [[EOS] + ctx + [v] for v in cands]
        x = torch.tensor(seqs, dtype=torch.long).cuda()
        with torch.autocast("cuda", dtype=torch.bfloat16):
            lg = model(x).float()
        lp = torch.log_softmax(lg, -1)
        cand = torch.tensor(cands).cuda()
        a = lp[:, -2, :].gather(1, cand[:, None])[:, 0]
        b = lp[:, -1, sig]
        return (a + b).tolist()

    val = np.memmap(os.path.join(DATOS, args.val), dtype=np.uint16, mode="r")
    eos = np.flatnonzero(val == EOS)
    rng = np.random.default_rng(5)
    buenas, erratas = [], []
    for k in rng.permutation(len(eos) - 1):
        linea = val[eos[k] + 1:eos[k + 1]].astype(np.int64).tolist()
        for j in range(len(linea) - 1):
            t, sig = linea[j], linea[j + 1]
            if t < FIRST_WORD_ID or sig < FIRST_WORD_ID:
                continue
            w = words[t]
            if not w.isalpha():
                continue
            ctx = linea[max(0, j - ctxmax):j]
            cs = candidatas(w, stoi)
            if cs:
                buenas.append((ctx, t, sig, cs))
                # errata: una de las vecinas que existen, como si la hubieras escrito
                e = int(rng.choice(sorted(cs)))
                erratas.append((ctx, e, sig, candidatas(words[e], stoi), t))
        if len(buenas) >= args.casos:
            break
    buenas, erratas = buenas[:args.casos], erratas[:args.casos]
    print(f"{len(buenas)} palabras buenas con vecinas que existen, {len(erratas)} erratas, frases de {args.val}\n")

    def ventaja(ctx, w, cs, sig):
        cs = list(cs)
        s = puntua(ctx, [w] + cs, sig)
        i = int(np.argmax(s[1:]))
        return s[1 + i] - s[0], cs[i]

    rb = [(words[w], len(words[w])) + ventaja(ctx, w, cs, sig) for ctx, w, sig, cs in buenas]
    re = [(len(words[t]), t) + ventaja(ctx, e, cs, sig) for ctx, e, sig, cs, t in erratas if cs]

    print(f"{'umbral':>10} {'largo mín.':>10} {'arregla':>9} {'cambia mal':>11} {'estropea':>9}   (las que más estropea)")
    for x in (5, 10, 20, 50, 100, 300):
        for lmin in (2, 3, 4):
            L = np.log(x)
            ok = sum(1 for n, t, d, v in re if n >= lmin and d > L and v == t)
            otra = sum(1 for n, t, d, v in re if n >= lmin and d > L and v != t)
            n_e = sum(1 for n, *_ in re if n >= lmin)
            mal = [w for w, n, d, v in rb if n >= lmin and d > L]
            n_b = sum(1 for _, n, *_ in rb if n >= lmin)
            por = Counter(mal).most_common(5)
            print(f"{'×' + str(x):>10} {lmin:>10} {ok / n_e * 100:8.1f} % {otra / n_e * 100:9.1f} % "
                  f"{len(mal) / n_b * 100:8.2f} %   {', '.join(f'{w} {c}' for w, c in por)}")


if __name__ == "__main__":
    main()
