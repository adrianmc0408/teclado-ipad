"""Banco de pruebas de la autocorrección: erratas de tecla vecina, letra que falta, letra
de más y letras cambiadas de orden.

Coge palabras de frases de chat (`tokens_val_movil.bin`), les mete una errata como las de
escribir rápido, simula dónde cayó cada toque (teclado dividido) y aplica la misma lógica
que `TextEngine.correction`:

  - solo se corrige si lo escrito no es una palabra (si la errata da otra palabra que
    existe, «cada» por «casa», es cosa de la corrección de la palabra anterior);
  - sustituciones (lo que ya hace): palabras de la misma longitud con 1 letra distinta (2
    si tiene 5 o más), con un coste por letra que depende de dónde tocaste;
  - ediciones (nuevo): quitar una letra, poner una que falta o cambiar dos de orden, con
    un coste fijo (menor si la letra de más es una repetida: «caasa»);
  - puntuación = coste + log P(palabra | frase); se corrige si pasa del umbral de lo escrito.

En el teclado también propone candidatas el corrector de Apple (`UITextChecker`), que
aquí no se puede usar: esto mide lo que aporta buscarlas con el vocabulario propio.

Además mide cuánto estropea: palabras que querías escribir tal cual pero no están en el
vocabulario (nombres, jerga), simuladas quitando la palabra del vocabulario.

Uso:  python probar_correccion.py [--casos 1500] [--modelo respaldo_v6_movil]
"""
import argparse
import math
import os
from collections import defaultdict

import numpy as np
import torch

from comun import DATOS, EOS, FIRST_WORD_ID, read_vocab
from entrenar import TecladoLM
from probar_erratas import VEC
from probar_tildes import suelta
from simular_toques import teclado

LET = "abcdefghijklmnñopqrstuvwxyz"
TYPED_SCORE = math.log(1e-7) - 2 + 1.5      # como en TextEngine.correction


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--casos", type=int, default=1500, help="por tipo de errata")
    ap.add_argument("--modelo", default="respaldo_v6_movil")
    ap.add_argument("--val", default="tokens_val_movil.bin")
    args = ap.parse_args()
    base = os.path.dirname(os.path.abspath(__file__))
    rng = np.random.default_rng(11)

    st = torch.load(os.path.join(base, args.modelo, "checkpoint.pt"), map_location="cuda")
    c = st["cfg"]
    model = TecladoLM(c["vocab"], c["dim"], c["layers"], c["heads"], c["ctx"]).cuda()
    model.load_state_dict(st["model"])
    model.eval()
    words, _, _ = read_vocab(os.path.join(base, args.modelo, "vocab_es.tsv"))

    # vocabulario plegado (sin tildes, ñ → n como Fold.loose) y por longitud
    loose = defaultdict(list)
    for i in range(FIRST_WORD_ID, len(words)):
        w = words[i]
        if w.isalpha():
            loose[suelta(w)].append(i)
    bylen = defaultdict(list)
    for k, ids in loose.items():
        bylen[len(k)].append(k)
    lidx = {ch: n for n, ch in enumerate(LET)}
    codes = {n: np.array([[lidx.get(ch, 0) for ch in k] for k in ks], dtype=np.int64) for n, ks in bylen.items()}
    vocab_set = set(loose)

    # geometría: centros de cada letra (también las fantasma), en anchos de tecla
    teclas, unit, rh = teclado(True)
    centros = defaultdict(list)
    for t in teclas:
        if not t.especial and t.ch.isalpha():
            centros[t.ch].append((t.cx / unit, t.cy / unit))
    centros["ñ"] = centros.get("ñ") or centros["n"]
    visibles = {t.ch: (t.cx / unit, t.cy / unit) for t in teclas if not t.especial and not t.fantasma}

    def toque(ch, hacia=None):
        x, y = visibles[ch]
        if hacia:                      # errata de tecla vecina: el dedo cayó entre las dos
            hx, hy = visibles[hacia]
            x, y = hx + 0.4 * (x - hx), hy + 0.4 * (y - hy)
        return x + rng.normal(0, 0.15), y + rng.normal(0, 0.15)

    def d2(ch, p):
        return min((cx - p[0]) ** 2 + (cy - p[1]) ** 2 for cx, cy in centros[ch])

    # ------------------------------------------------------------------ casos
    val = np.memmap(os.path.join(DATOS, args.val), dtype=np.uint16, mode="r")
    eos = np.flatnonzero(val == EOS)
    ctxmax = c["ctx"] - 2
    tipos = ["vecina", "falta", "sobra", "cambiadas", "desconocida", "rara"]
    sin_errata = ("desconocida", "rara")
    casos = {t: [] for t in tipos}
    otra_palabra = defaultdict(int)
    for k in rng.permutation(len(eos) - 1):
        linea = val[eos[k] + 1:eos[k + 1]].astype(np.int64).tolist()
        for j, t in enumerate(linea):
            if t < FIRST_WORD_ID:
                continue
            w = suelta(words[t])
            if len(w) < 3 or not all(ch in visibles for ch in w):
                continue
            ctx = linea[max(0, j - ctxmax):j]
            tipo = tipos[rng.integers(len(tipos))]
            if len(casos[tipo]) >= args.casos:
                continue
            if tipo == "vecina":
                i = rng.integers(len(w))
                n = VEC.get(w[i], [])
                if not n:
                    continue
                e = str(rng.choice(n))
                typed = w[:i] + e + w[i + 1:]
                pts = [toque(e, hacia=w[i]) if q == i else toque(ch) for q, ch in enumerate(typed)]
            elif tipo == "falta":
                i = rng.integers(len(w))
                typed = w[:i] + w[i + 1:]
                pts = [toque(ch) for ch in typed]
            elif tipo == "sobra":
                i = rng.integers(1, len(w) + 1)
                prev = w[i - 1]
                extra = prev if rng.random() < 0.5 else str(rng.choice(VEC.get(prev, [prev])))
                typed = w[:i] + extra + w[i:]
                pts = [toque(ch) for ch in typed]
            elif tipo == "cambiadas":
                i = rng.integers(len(w) - 1)
                if w[i] == w[i + 1]:
                    continue
                typed = w[:i] + w[i + 1] + w[i] + w[i + 2:]
                pts = [toque(ch) for ch in typed]
            else:
                # «rara»: palabra poco frecuente (más allá de la 15.000), como un nombre o jerga
                if tipo == "rara" and t < 15000:
                    continue
                typed = w
                pts = [toque(ch) for ch in typed]
            if tipo not in sin_errata and typed in vocab_set:
                otra_palabra[tipo] += 1
                continue
            casos[tipo].append((ctx, t, w, typed, pts))
        if all(len(v) >= args.casos for v in casos.values()):
            break

    @torch.no_grad()
    def lp(ctx):
        x = torch.tensor([[EOS] + ctx], dtype=torch.long).cuda()
        with torch.autocast("cuda", dtype=torch.bfloat16):
            lg = model(x).float()
        return torch.log_softmax(lg[0, -1], -1).cpu().numpy()

    # ------------------------------------------------------------------ candidatas
    def candidatas(typed, pts, a, excluir):
        """[(tipo, puntuación sin coste de edición, palabra plegada)]"""
        out = []
        n = len(typed)
        # sustituciones (como ahora)
        if n in codes:
            cod = codes[n]
            tc = np.array([lidx.get(ch, 0) for ch in typed])
            D = np.array([[d2(ch, p) for ch in LET] for p in pts])         # n × 27
            dt = D[np.arange(n), tc]
            mism = cod != tc
            nm = mism.sum(1)
            ok = (nm >= 1) & ((nm == 1) | ((nm == 2) & (n >= 5)))
            if ok.any():
                sub = -0.8 - 1.8 * np.maximum(0, D[np.arange(n), cod] - dt)
                cost = (sub * mism).sum(1)
                for r in np.flatnonzero(ok):
                    k = bylen[n][r]
                    if k in excluir:
                        continue
                    out.append(("sub", cost[r] + max(a[i] for i in loose[k]), k))
        # ediciones (nuevo)
        def mira(k, tipo):
            if k in loose and k not in excluir:
                out.append((tipo, max(a[i] for i in loose[k]), k))
        for i in range(n):
            doble = (i > 0 and typed[i] == typed[i - 1]) or (i + 1 < n and typed[i] == typed[i + 1])
            mira(typed[:i] + typed[i + 1:], "sobra2" if doble else "sobra")
        for i in range(n + 1):
            for ch in LET:
                if ch == "ñ":
                    continue
                mira(typed[:i] + ch + typed[i:], "falta")
        for i in range(n - 1):
            if typed[i] != typed[i + 1]:
                mira(typed[:i] + typed[i + 1] + typed[i] + typed[i + 2:], "cambiadas")
        return out

    print("Calculando candidatas y probabilidades...", flush=True)
    res = {t: [] for t in tipos}
    for tipo in tipos:
        for ctx, t, w, typed, pts in casos[tipo]:
            a = lp(ctx)
            excluir = {w} if tipo in sin_errata else set()
            res[tipo].append((w, candidatas(typed, pts, a, excluir)))

    configs = [("como ahora (sustituciones)", None)]
    for e in (-3.0, -4.0, -5.0, -6.0, -7.0, -8.0):
        configs.append((f"+ ediciones {e:+.0f}, repetida {e + 1.5:+.1f}",
                        {"sobra": e, "sobra2": e + 1.5, "falta": e, "cambiadas": e}))

    print(f"\n{len(casos['vecina'])} casos por tipo. Erratas que daban otra palabra (no entran): "
          + ", ".join(f"{k} {v}" for k, v in otra_palabra.items()))
    print(f"\n{'':36}" + "".join(f"{t:>20}" for t in tipos[:-2]) + f"{'desconocida':>14}{'rara':>10}")
    print(f"{'':36}" + "".join(f"{'arregla / otra':>20}" for _ in tipos[:-2]) + f"{'estropea':>14}{'estropea':>10}")
    for nombre, costes in configs:
        fila = f"{nombre:36}"
        for tipo in tipos:
            ok = mal = 0
            for w, cands in res[tipo]:
                best, bs = None, TYPED_SCORE
                for kind, s, k in cands:
                    if kind != "sub":
                        if costes is None:
                            continue
                        s += costes[kind]
                    if s > bs:
                        best, bs = k, s
                if best is None:
                    continue
                if best == w:
                    ok += 1
                else:
                    mal += 1
            nt = max(1, len(res[tipo]))
            if tipo == "desconocida":
                fila += f"{(ok + mal) / nt * 100:13.1f}%"
            elif tipo == "rara":
                fila += f"{(ok + mal) / nt * 100:9.1f}%"
            else:
                fila += f"{ok / nt * 100:11.1f}% /{mal / nt * 100:5.1f}%"
        print(fila, flush=True)


if __name__ == "__main__":
    main()
