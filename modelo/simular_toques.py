"""Simulador de toques: mide cuántas letras acierta el teclado con las zonas dinámicas.

Coge frases reales del conjunto de validación y simula que alguien las escribe rápido:
cada toque cae alrededor del centro de su tecla con un desvío aleatorio (gaussiano, en
fracción del tamaño de la tecla). Después decide qué tecla se lleva cada toque con la
misma lógica que `KeyboardView.resolve` y las probabilidades de letra de
`TextEngine.letterProbabilities`, y cuenta los aciertos.

Todas las configuraciones se prueban con los MISMOS toques, para compararlas bien.

Uso:  python simular_toques.py [--palabras 3000] [--modelos respaldo_v2,salida] [--dividido]
"""
import argparse
import bisect
import math
import os
import time
import unicodedata

import numpy as np

from comun import EOS, FIRST_WORD_ID, NUM, PUNCT, UNK, read_model, read_vocab, DATOS
from probar import Modelo

FILAS = ["qwertyuiop", "asdfghjklñ", "zxcvbnm,."]
LETRAS = "".join(FILAS).replace(",", "").replace(".", "")


# ---------------------------------------------------------------- teclado
class Tecla:
    def __init__(self, ch, x, y, w, h, especial=False, fantasma=False):
        self.ch, self.x, self.y, self.w, self.h = ch, x, y, w, h
        self.especial, self.fantasma = especial, fantasma

    def dentro(self, px, py, dx=0.0, dy=0.0):
        """Como CGRect.insetBy(dx:dy:).contains: dx/dy positivos encogen."""
        return (self.x + dx <= px < self.x + self.w - dx) and (self.y + dy <= py < self.y + self.h - dy)

    @property
    def cx(self):
        return self.x + self.w / 2

    @property
    def cy(self):
        return self.y + self.h / 2


def coloca(fila, x0, ancho, y, unit, gap, rh):
    """Réplica de placeRow en KeyboardView.swift. fila: lista de (ch, units, flex, especial);
    especial None = sangría (no se dibuja ni lleva hueco detrás)."""
    fixed = sum(0 if f > 0 else u * unit for _, u, f, _ in fila)
    flexsum = sum(f for _, _, f, _ in fila)
    huecos = (sum(1 for t in fila if t[3] is not None) - 1) * gap
    libre = max(0.0, ancho - fixed - huecos)
    x, out = x0, []
    for ch, u, f, esp in fila:
        w = libre * f / max(flexsum, 1e-3) if f > 0 else u * unit
        if esp is None:
            x += w
            continue
        out.append(Tecla(ch, x, y, w, rh, especial=esp))
        x += w + gap
    return out


def teclado(dividido, ancho_pantalla=834.0):
    """Teclas de letras (y las especiales vecinas) del iPad Pro 11" en vertical."""
    L = lambda s: [(c, 1, 0, False) for c in s]
    E = lambda u=1, f=0: ("·", u, f, True)
    if not dividido:
        margin, gap, vgap = 9.0, 10.0, 9.0
        unit = (ancho_pantalla - 2 * margin - 11 * gap) / 12.3
        rh = unit * 0.965
        filas = [[E()] + L("qwertyuiop") + [E(f=1)],
                 [E(f=1)] + L("asdfghjklñ") + [E()],
                 [E(f=1.88)] + L("zxcvbnm,.") + [E(f=1.58)]]
        teclas = []
        for r, fila in enumerate(filas):
            teclas += coloca(fila, margin, ancho_pantalla - 2 * margin, r * (rh + vgap), unit, gap, rh)
        return teclas, unit, rh
    unit, gap, vgap, margin = 55.0, 9.0, 10.0, 8.0
    rh = unit * 1.06
    left_w, right_w = 5.35 * unit + 4 * gap, 6.4 * unit + 5 * gap
    izq = [L("qwert"), [("", 0.35, 0, None)] + L("asdfg"), [E(1.35)] + L("zxcv")]
    der = [L("yuiop") + [E(1.4)], L("hjklñ") + [E(1.4)], L("bnm,.") + [E(1.4)]]
    fant_izq, fant_der = ["y", "h", "b"], ["t", "g", "v"]
    teclas = []
    for r in range(3):
        y = r * (rh + vgap)
        li = coloca(izq[r], margin, left_w, y, unit, gap, rh)
        ld = coloca(der[r], ancho_pantalla - margin - right_w, right_w, y, unit, gap, rh)
        teclas += li + ld
        last, first = li[-1], ld[0]
        teclas.append(Tecla(fant_izq[r], last.x + last.w + gap, y, unit, rh, fantasma=True))
        teclas.append(Tecla(fant_der[r], first.x - gap - unit, y, unit, rh, fantasma=True))
    return teclas, unit, rh


def resuelve(teclas, px, py, probs, fuerza=0.5, nucleo=(0.22, 0.2), suelo=0.002):
    """Réplica de KeyboardView.resolve. Devuelve el carácter (o '·' si cae en una especial)."""
    top = min(t.y for t in teclas if not t.fantasma)
    if py < top:
        py = top + 1
    for t in teclas:
        if t.especial and not t.fantasma and t.dentro(px, py, -4, -5):
            return "·"
    cands = [t for t in teclas if not t.especial and t.dentro(px, py, -t.w * 0.7, -t.h * 0.6)]
    if not cands:
        return None
    for t in cands:
        if not t.fantasma and t.dentro(px, py, t.w * nucleo[0], t.h * nucleo[1]):
            return t.ch
    uniforme = 1.0 / 27.0
    mejor, mejor_s = None, -1e9
    for t in cands:
        nx = (px - t.cx) / (t.w * 0.5)
        ny = (py - t.cy) / (t.h * 0.55)
        s = -1.1 * (nx * nx + ny * ny)
        if t.ch.isalpha() and probs is not None and fuerza > 0:
            s += fuerza * math.log(max(probs.get(t.ch, 0.0), suelo) / uniforme)
        if t.fantasma:
            s -= 0.8
        if s > mejor_s:
            mejor, mejor_s = t.ch, s
    return mejor


# ---------------------------------------------------------------- letras
def pliega(w):
    """Fold.scalars: minúsculas y sin tildes, la ñ se queda."""
    w = w.lower().replace("ñ", "\0")
    w = "".join(c for c in unicodedata.normalize("NFD", w) if unicodedata.category(c) != "Mn")
    return w.replace("\0", "ñ")


class Letras:
    """Probabilidad de la siguiente letra a partir del vocabulario y P(palabra | contexto)."""

    def __init__(self, words):
        pleg = [(pliega(w), i) for i, w in enumerate(words) if i >= FIRST_WORD_ID]
        pleg.sort()
        self.claves = [p for p, _ in pleg]
        self.ids = np.array([i for _, i in pleg])
        maxl = max(len(p) for p in self.claves) + 1
        idx = {c: k for k, c in enumerate(LETRAS)}
        self.cod = np.full((len(pleg), maxl), -1, dtype=np.int16)
        for r, p in enumerate(self.claves):
            for j, c in enumerate(p):
                self.cod[r, j] = idx.get(c, -1)

    def probs(self, prefijo, pw):
        lo = bisect.bisect_left(self.claves, prefijo)
        hi = bisect.bisect_left(self.claves, prefijo + "￿")
        if hi <= lo:
            return {}
        L = len(prefijo)
        c = self.cod[lo:hi, L].astype(np.int64)
        w = pw[self.ids[lo:hi]]
        ok = c >= 0
        acc = np.bincount(c[ok], weights=w[ok], minlength=len(LETRAS))
        t = acc.sum()
        if t <= 0:
            return {}
        return {LETRAS[k]: v / t for k, v in enumerate(acc) if v > 0}


# ---------------------------------------------------------------- simulación
def frases(words, n_pal, rng, fichero="tokens_val.bin"):
    """(contexto_ids, palabra) del conjunto de validación, solo palabras escribibles."""
    val = np.memmap(os.path.join(DATOS, fichero), dtype=np.uint16, mode="r")
    eos = np.flatnonzero(val == EOS)
    out = []
    for k in rng.permutation(len(eos) - 1):
        a, b = eos[k] + 1, eos[k + 1]
        linea = val[a:b].astype(np.int64)
        for j, t in enumerate(linea):
            if t < FIRST_WORD_ID:
                continue
            p = pliega(words[t])
            if len(p) < 1 or any(c not in LETRAS for c in p):
                continue
            out.append((linea[max(0, j - 63):j].tolist(), int(t)))
        if len(out) >= n_pal:
            break
    return out[:n_pal]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--palabras", type=int, default=3000)
    ap.add_argument("--modelos", default="respaldo_v2,salida")
    ap.add_argument("--dividido", action="store_true")
    ap.add_argument("--desvios", default="0.25,0.35")
    ap.add_argument("--val", default="tokens_val.bin",
                    help="frases de prueba: tokens_val.bin (web), tokens_val_movil.bin (chat como en el móvil)")
    ap.add_argument("--desconocidas", action="store_true",
                    help="como si cada palabra no estuviera en el vocabulario (nombres, jerga...)")
    args = ap.parse_args()
    rng = np.random.default_rng(7)
    words, _, freq = read_vocab(os.path.join(DATOS, "vocab_es.tsv"))
    uni = np.array(freq, dtype=np.float64)
    uni /= uni.sum()
    letras = Letras(words)
    teclas, unit, rh = teclado(args.dividido)
    pos = {t.ch: t for t in teclas if not t.especial and not t.fantasma}
    muestras = frases(words, args.palabras, rng, args.val)
    n_letras = sum(len(pliega(words[t])) for _, t in muestras)
    print(f"Teclado {'dividido' if args.dividido else 'completo'}, {len(muestras)} palabras, {n_letras} letras, frases de {args.val}")

    # P(palabra | contexto) de cada modelo (y sin modelo: solo frecuencias)
    fuentes = {"sin modelo (frecuencias)": [uni] * len(muestras)}
    for carpeta in args.modelos.split(","):
        t0 = time.time()
        m = Modelo(os.path.join(os.path.dirname(os.path.abspath(__file__)), carpeta))
        pws = []
        for ctx, _ in muestras:
            lg = m.logits(ctx)
            p = np.exp(lg - lg.max())
            pws.append(p / p.sum())
        fuentes[f"modelo {carpeta} ({m.cfg['dim']}×{m.cfg['layers']})"] = pws
        print(f"  {carpeta}: {time.time() - t0:.0f} s")

    configs = [("sin zonas", 0.0, (0.22, 0.2)), ("actual (0,5)", 0.5, (0.22, 0.2)),
               ("fuerza 0,75", 0.75, (0.22, 0.2)), ("fuerza 1,0", 1.0, (0.22, 0.2)),
               ("fuerza 1,0 núcleo pequeño", 1.0, (0.3, 0.28)), ("fuerza 1,5 núcleo pequeño", 1.5, (0.3, 0.28))]

    for sd in [float(s) for s in args.desvios.split(",")]:
        # mismos toques para todo
        toques = []
        for _, t in muestras:
            p = pliega(words[t])
            toques.append([(pos[c].cx + rng.normal(0, sd) * pos[c].w, pos[c].cy + rng.normal(0, sd) * pos[c].h)
                           for c in p])
        print(f"\nDesvío del dedo: {sd:.2f} de tecla  (letras falladas; palabras con algún fallo)")
        for nombre_f, pws in fuentes.items():
            print(f"  {nombre_f}")
            for nombre_c, fuerza, nucleo in configs:
                if fuerza == 0 and nombre_f != "sin modelo (frecuencias)":
                    continue
                mal_l = mal_p = 0
                for (ctx, t), tq, pw in zip(muestras, toques, pws):
                    p = pliega(words[t])
                    if args.desconocidas:
                        pw = pw.copy()
                        pw[t] = 0.0
                    fallo = False
                    for j, (x, y) in enumerate(tq):
                        pr = letras.probs(p[:j], pw) if fuerza > 0 else None
                        if resuelve(teclas, x, y, pr, fuerza, nucleo) != p[j]:
                            mal_l += 1
                            fallo = True
                    mal_p += fallo
                print(f"    {nombre_c:28} {mal_l / n_letras * 100:5.2f} %   {mal_p / len(muestras) * 100:5.1f} %")


if __name__ == "__main__":
    main()
