"""Paso 3: prueba el modelo exportado (modelo_es.bin) sin PyTorch, solo con numpy.

Es también la implementación de referencia que luego se porta a Swift para el
teclado: lo que haga este fichero es exactamente lo que hará el iPad.

Uso:  python probar.py            (modo interactivo)
      python probar.py --demo     (frases de ejemplo)
"""
import argparse
import os
import sys

import numpy as np

from comun import (EOS, FIRST_WORD_ID, MODELO, NUM, SALIDA, UNK, VOCAB, read_model,
                   read_vocab, tokenize)

BASE = os.path.dirname(os.path.abspath(__file__))


class Modelo:
    def __init__(self, carpeta):
        self.cfg, self.w = read_model(os.path.join(carpeta, MODELO))
        self.words, self.display, self.freq = read_vocab(os.path.join(carpeta, VOCAB))
        self.stoi = {w: i for i, w in enumerate(self.words)}

    # ---------------------------------------------------------- red neuronal
    @staticmethod
    def _ln(x, g, b, eps):
        m = x.mean(-1, keepdims=True)
        v = ((x - m) ** 2).mean(-1, keepdims=True)
        return (x - m) / np.sqrt(v + eps) * g + b

    @staticmethod
    def _gelu(x):
        return 0.5 * x * (1 + np.tanh(0.7978845608028654 * (x + 0.044715 * x ** 3)))

    def logits(self, ids):
        c, w = self.cfg, self.w
        ids = ([EOS] + list(ids))[-c["ctx"]:]   # EOS = inicio de frase
        T, D, H = len(ids), c["dim"], c["heads"]
        eps = c["layernorm_eps"]
        x = w["tok"][ids] + w["pos"][:T]
        mask = np.triu(np.full((T, T), -np.inf), 1)
        for i in range(c["layers"]):
            p = f"blocks.{i}."
            h = self._ln(x, w[p + "ln1.weight"], w[p + "ln1.bias"], eps)
            qkv = h @ w[p + "qkv.weight"].T + w[p + "qkv.bias"]
            q, k, v = (a.reshape(T, H, D // H).transpose(1, 0, 2) for a in np.split(qkv, 3, -1))
            att = q @ k.transpose(0, 2, 1) / np.sqrt(D // H) + mask
            att = np.exp(att - att.max(-1, keepdims=True))
            att /= att.sum(-1, keepdims=True)
            y = (att @ v).transpose(1, 0, 2).reshape(T, D)
            x = x + y @ w[p + "proj.weight"].T + w[p + "proj.bias"]
            h = self._ln(x, w[p + "ln2.weight"], w[p + "ln2.bias"], eps)
            h = self._gelu(h @ w[p + "fc1.weight"].T + w[p + "fc1.bias"])
            x = x + h @ w[p + "fc2.weight"].T + w[p + "fc2.bias"]
        x = self._ln(x[-1], w["ln_f.weight"], w["ln_f.bias"], eps)
        return x @ w["tok"].T

    def probs(self, ids):
        l = self.logits(ids)
        e = np.exp(l - l.max())
        return e / e.sum()

    # ---------------------------------------------------------- uso teclado
    def contexto(self, texto):
        """Separa el texto en ids de contexto y la palabra a medio escribir."""
        parcial = ""
        if texto and not texto[-1].isspace():
            toks = tokenize(texto)
            if toks and toks[-1][2] and texto.rstrip().endswith(toks[-1][1]):
                parcial = toks[-1][0]
                texto = texto[: len(texto) - len(toks[-1][1])]
        ids = []
        for n, _, _ in tokenize(texto):
            ids.append(NUM if n == "<num>" else self.stoi.get(n, UNK))
        return ids, parcial

    def sugerir(self, texto, n=5):
        ids, parcial = self.contexto(texto)
        p = self.probs(ids)
        cand = [(p[i], i) for i in range(FIRST_WORD_ID, len(self.words))
                if self.words[i].startswith(parcial)]
        cand.sort(reverse=True)
        total = sum(pr for pr, _ in cand) or 1.0
        palabras = [(self.display[i], pr / total) for pr, i in cand[:n]]

        # Probabilidad de la siguiente letra: suma de las palabras compatibles.
        letras = {}
        L = len(parcial)
        for pr, i in cand:
            w = self.words[i]
            ch = w[L] if len(w) > L else "␣"
            letras[ch] = letras.get(ch, 0.0) + pr / total
        letras = sorted(letras.items(), key=lambda kv: -kv[1])
        return parcial, palabras, letras


def mostrar(m, texto):
    parcial, palabras, letras = m.sugerir(texto)
    print(f"\n» {texto!r}")
    print("  Sugerencias: " + "  |  ".join(f"{w} ({p*100:.0f}%)" for w, p in palabras))
    if parcial:
        print("  Siguiente letra (para agrandar su zona): " +
              "  ".join(f"{c}:{p*100:.0f}%" for c, p in letras[:8]))


DEMO = ["Hola, ¿qué tal ", "Mañana por la ", "Te llamo cuando ", "No sé si podré ",
        "Muchas gracias por ", "Vamos a ver qu", "Estoy en el traba", "Nos vemos en la pla"]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--carpeta", default=SALIDA)
    ap.add_argument("--demo", action="store_true")
    args = ap.parse_args()
    m = Modelo(args.carpeta)
    print(f"Modelo cargado: {m.cfg['vocab']} palabras, dim {m.cfg['dim']}, {m.cfg['layers']} capas")
    if args.demo:
        for t in DEMO:
            mostrar(m, t)
        return
    print("Escribe una frase (deja la última palabra a medias o termina en espacio). "
          "Línea vacía para salir.")
    for line in sys.stdin:
        line = line.rstrip("\n")
        if not line:
            break
        mostrar(m, line)


if __name__ == "__main__":
    main()
