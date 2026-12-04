"""Compara modelos guardados en varios textos de validación (pérdida y acierto de la 1ª sugerencia).

Uso:  python evaluar.py respaldo_v4_tildes salida --val tokens_val_charla.bin tokens_val_tildes.bin
Cada modelo es una carpeta con checkpoint.pt. Siempre las mismas frases (semilla fija).
"""
import argparse
import os

import numpy as np
import torch
import torch.nn.functional as F

from comun import DATOS
from entrenar import TecladoLM

BASE = os.path.dirname(os.path.abspath(__file__))


@torch.no_grad()
def mide(model, data, ctx, n=200, bs=64):
    rng = np.random.default_rng(0)
    loss = hit = tot = 0.0
    for _ in range(n):
        ix = rng.integers(0, len(data) - ctx - 1, bs)
        x = torch.from_numpy(np.stack([data[i:i + ctx] for i in ix]).astype(np.int64)).cuda()
        y = torch.from_numpy(np.stack([data[i + 1:i + 1 + ctx] for i in ix]).astype(np.int64)).cuda()
        with torch.autocast("cuda", dtype=torch.bfloat16):
            lg = model(x).float()
        loss += F.cross_entropy(lg.view(-1, lg.size(-1)), y.view(-1)).item()
        hit += (lg.argmax(-1) == y).float().mean().item()
        tot += 1
    return loss / tot, hit / tot * 100


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("modelos", nargs="+")
    ap.add_argument("--val", nargs="+", default=["tokens_val_charla.bin", "tokens_val_tildes.bin"])
    args = ap.parse_args()
    vals = {v: np.memmap(os.path.join(DATOS, v), dtype=np.uint16, mode="r") for v in args.val}
    print(f"{'modelo':24}" + "".join(f"{v:>34}" for v in args.val))
    for m in args.modelos:
        st = torch.load(os.path.join(BASE, m, "checkpoint.pt"), map_location="cuda")
        c = st["cfg"]
        model = TecladoLM(c["vocab"], c["dim"], c["layers"], c["heads"], c["ctx"]).cuda()
        model.load_state_dict(st["model"])
        model.eval()
        fila = f"{m:24}"
        for v, d in vals.items():
            l, a = mide(model, d, c["ctx"])
            fila += f"{f'pérdida {l:.3f}  acierta {a:.1f} %':>34}"
        print(fila, flush=True)


if __name__ == "__main__":
    main()
