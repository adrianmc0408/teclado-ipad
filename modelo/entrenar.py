"""Paso 2: entrena el modelo de idioma del teclado y lo exporta.

Uso:  python entrenar.py [--minutos 60] [--dim 256] [--capas 4]

Genera en salida/:
  modelo_es.bin   modelo cuantizado a int8 (lo que irá dentro del teclado)
  vocab_es.tsv    copia del vocabulario
  checkpoint.pt   pesos completos para seguir entrenando
"""
import argparse
import json
import math
import os
import shutil
import time

import numpy as np
import torch
import torch.nn as nn
import torch.nn.functional as F

from comun import (DATOS, EOS, FIRST_WORD_ID, IDIOMA, MODELO, NUM, SALIDA, UNK, VOCAB,
                   progreso, read_vocab, tokenize, write_model)

BASE = os.path.dirname(os.path.abspath(__file__))


# ------------------------------------------------------------------- modelo
class Block(nn.Module):
    def __init__(self, d, heads):
        super().__init__()
        self.heads = heads
        self.ln1 = nn.LayerNorm(d)
        self.qkv = nn.Linear(d, 3 * d)
        self.proj = nn.Linear(d, d)
        self.ln2 = nn.LayerNorm(d)
        self.fc1 = nn.Linear(d, 4 * d)
        self.fc2 = nn.Linear(4 * d, d)

    def forward(self, x):
        B, T, D = x.shape
        q, k, v = self.qkv(self.ln1(x)).split(D, dim=2)
        sh = lambda t: t.view(B, T, self.heads, D // self.heads).transpose(1, 2)
        y = F.scaled_dot_product_attention(sh(q), sh(k), sh(v), is_causal=True)
        x = x + self.proj(y.transpose(1, 2).reshape(B, T, D))
        return x + self.fc2(F.gelu(self.fc1(self.ln2(x)), approximate="tanh"))


class TecladoLM(nn.Module):
    def __init__(self, vocab, dim, layers, heads, ctx):
        super().__init__()
        self.ctx = ctx
        self.tok = nn.Embedding(vocab, dim)
        self.pos = nn.Embedding(ctx, dim)
        self.blocks = nn.ModuleList(Block(dim, heads) for _ in range(layers))
        self.ln_f = nn.LayerNorm(dim)
        self.apply(self._init)

    @staticmethod
    def _init(m):
        if isinstance(m, (nn.Linear, nn.Embedding)):
            nn.init.normal_(m.weight, std=0.02)
        if isinstance(m, nn.Linear) and m.bias is not None:
            nn.init.zeros_(m.bias)

    def forward(self, idx):
        T = idx.shape[1]
        x = self.tok(idx) + self.pos(torch.arange(T, device=idx.device))
        for b in self.blocks:
            x = b(x)
        return self.ln_f(x) @ self.tok.weight.T   # salida atada al embedding


# ------------------------------------------------------------------- datos
def load(name):
    return np.memmap(os.path.join(DATOS, name), dtype=np.uint16, mode="r")


def load_train(prefijo="tokens_train"):
    """tokens_train.bin más los que añade ampliar_datos.py (tokens_train_2.bin, ...).
    Con --corpus tildes usa tokens_tildes*.bin (lo que deja filtrar_tildes.py)."""
    nombres = sorted(f for f in os.listdir(DATOS)
                     if f.startswith(prefijo) and f.endswith(".bin"))
    partes = [load(n) for n in nombres]
    if len(partes) > 1:
        print("Corpus:", ", ".join(f"{n} ({len(p)/1e6:.0f} M)" for n, p in zip(nombres, partes)))
    return partes[0] if len(partes) == 1 else np.concatenate(partes)


def batch(data, bs, ctx, device):
    ix = np.random.randint(0, len(data) - ctx - 1, bs)
    x = np.stack([data[i:i + ctx] for i in ix]).astype(np.int64)
    y = np.stack([data[i + 1:i + 1 + ctx] for i in ix]).astype(np.int64)
    return (torch.from_numpy(x).to(device, non_blocking=True),
            torch.from_numpy(y).to(device, non_blocking=True))


@torch.no_grad()
def evaluate(model, val, args, device, amp, n=40):
    model.eval()
    loss_sum, hit1, hit3, nw = 0.0, 0, 0, 0
    for _ in range(n):
        x, y = batch(val, args.batch, args.ctx, device)
        with amp:
            logits = model(x)
        loss_sum += F.cross_entropy(logits.float().view(-1, logits.size(-1)), y.view(-1)).item()
        mask = y >= FIRST_WORD_ID                       # solo palabras
        top3 = logits.topk(3, dim=-1).indices
        hit1 += (top3[..., 0] == y)[mask].sum().item()
        hit3 += (top3 == y[..., None]).any(-1)[mask].sum().item()
        nw += mask.sum().item()
    model.train()
    return loss_sum / n, hit1 / max(nw, 1), hit3 / max(nw, 1)


# ------------------------------------------------------------------- ejemplos
FRASES = ["Mañana por la", "Hola, ¿qué tal", "Te llamo cuando", "Muchas gracias por",
          "No sé si", "Nos vemos en el", "¿Has visto la", "Estoy muy"]
if IDIOMA == "en":
    FRASES = ["See you", "Thank you so", "I don't know", "Let me know if",
              "What time is the", "I'm going to", "Have you seen the", "I'll call you"]


@torch.no_grad()
def ejemplos(model, words, display, device, ctx):
    stoi = {w: i for i, w in enumerate(words)}
    model.eval()
    out = []
    for frase in FRASES:
        ids = [EOS] + [NUM if n == "<num>" else stoi.get(n, UNK) for n, _, _ in tokenize(frase)]
        x = torch.tensor([ids[-ctx:]], device=device)
        logits = model(x)[0, -1].float()
        logits[:FIRST_WORD_ID] = -1e9
        p = torch.softmax(logits, -1)
        top = p.topk(3)
        out.append({"frase": frase,
                    "sug": [[display[i], round(float(v) * 100, 1)]
                            for v, i in zip(top.values.tolist(), top.indices.tolist())]})
    model.train()
    return out


# ------------------------------------------------------------------- export
def export(model, cfg, path):
    sd = {k: v.detach().float().cpu().numpy() for k, v in model.state_dict().items()}
    tensors = [("tok", sd["tok.weight"]), ("pos", sd["pos.weight"])]
    for i in range(cfg["layers"]):
        p = f"blocks.{i}."
        for name in ["ln1.weight", "ln1.bias", "qkv.weight", "qkv.bias",
                     "proj.weight", "proj.bias", "ln2.weight", "ln2.bias",
                     "fc1.weight", "fc1.bias", "fc2.weight", "fc2.bias"]:
            tensors.append((p + name, sd[p + name]))
    tensors += [("ln_f.weight", sd["ln_f.weight"]), ("ln_f.bias", sd["ln_f.bias"])]
    write_model(path, cfg, tensors)


# ------------------------------------------------------------------- main
def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--minutos", type=float, default=60, help="tiempo de entrenamiento")
    ap.add_argument("--dim", type=int, default=256)
    ap.add_argument("--capas", type=int, default=4)
    ap.add_argument("--cabezas", type=int, default=4)
    ap.add_argument("--ctx", type=int, default=64)
    # 64 secuencias x 64 tokens: con 32.000 palabras de vocabulario, lotes mayores no caben
    # en los 8 GB de la 4060 y Windows tira de la RAM del sistema (100 veces más lento)
    ap.add_argument("--batch", type=int, default=64)
    ap.add_argument("--lr", type=float, default=None)
    ap.add_argument("--seguir", action="store_true", help="continuar desde checkpoint.pt")
    ap.add_argument("--corpus", default="", help="tildes: solo frases con tildes (filtrar_tildes.py)")
    ap.add_argument("--val", default="", help="fichero de validación (por defecto el del corpus)")
    ap.add_argument("--cpu", action="store_true")
    args = ap.parse_args()
    if args.lr is None:
        args.lr = 6e-4 if args.seguir else 1.5e-3

    device = "cuda" if torch.cuda.is_available() and not args.cpu else "cpu"
    if device == "cuda":
        print("GPU:", torch.cuda.get_device_name(0))
        torch.backends.cuda.matmul.allow_tf32 = True
        amp = torch.autocast("cuda", dtype=torch.bfloat16)
    else:
        print("AVISO: entrenando en CPU (será muy lento).")
        amp = torch.autocast("cpu", enabled=False)

    if args.corpus:
        train, val = load_train(f"tokens_{args.corpus}"), load(f"tokens_val_{args.corpus}.bin")
    else:
        train, val = load_train(), load("tokens_val.bin")
    if args.val:
        val = load(args.val)
    vocab = sum(1 for _ in open(os.path.join(DATOS, VOCAB), encoding="utf-8")) - 1
    cfg = {"vocab": vocab, "dim": args.dim, "layers": args.capas,
           "heads": args.cabezas, "ctx": args.ctx, "first_word_id": FIRST_WORD_ID,
           "gelu": "tanh", "layernorm_eps": 1e-5}
    model = TecladoLM(vocab, args.dim, args.capas, args.cabezas, args.ctx).to(device)
    n_params = sum(p.numel() for p in model.parameters())
    print(f"Modelo: {n_params/1e6:.1f} M parámetros (~{n_params/1e6:.0f} MB en int8); "
          f"corpus {len(train)/1e6:.0f} M tokens")

    os.makedirs(SALIDA, exist_ok=True)
    ckpt = os.path.join(SALIDA, "checkpoint.pt")
    decay = [p for n, p in model.named_parameters() if p.dim() == 2]
    nodecay = [p for n, p in model.named_parameters() if p.dim() < 2]
    opt = torch.optim.AdamW([{"params": decay, "weight_decay": 0.1},
                             {"params": nodecay, "weight_decay": 0.0}],
                            lr=args.lr, betas=(0.9, 0.95), fused=device == "cuda")
    if args.seguir and os.path.exists(ckpt):
        st = torch.load(ckpt, map_location=device)
        model.load_state_dict(st["model"])
        if "opt" in st:
            opt.load_state_dict(st["opt"])
        else:
            print("(optimizador nuevo: el checkpoint no lo trae, p. ej. tras ampliar_vocab_emojis.py)")
        print("Continuando desde checkpoint.pt")

    words, display, _ = read_vocab(os.path.join(DATOS, VOCAB))
    historial = []
    progreso(fase="entrenando", minutos=args.minutos, transcurrido=0, historial=historial,
             parametros=round(n_params / 1e6, 1), gpu=torch.cuda.get_device_name(0)
             if device == "cuda" else "CPU", ejemplos=ejemplos(model, words, display, device, args.ctx))
    budget = args.minutos * 60
    warmup = 300
    t0 = time.time()
    step, best = 0, float("inf")
    next_eval = 0.0
    while True:
        el = time.time() - t0
        frac = min(el / budget, 1.0)
        lr = args.lr * min(1.0, (step + 1) / warmup) * (0.1 + 0.9 * 0.5 * (1 + math.cos(math.pi * frac)))
        for g in opt.param_groups:
            g["lr"] = lr
        x, y = batch(train, args.batch, args.ctx, device)
        with amp:
            logits = model(x)
            loss = F.cross_entropy(logits.view(-1, vocab), y.view(-1))
        opt.zero_grad(set_to_none=True)
        loss.backward()
        torch.nn.utils.clip_grad_norm_(model.parameters(), 1.0)
        opt.step()
        step += 1

        if el >= next_eval or frac >= 1.0:
            next_eval = el + max(20.0, budget / 90)
            vl, a1, a3 = evaluate(model, val, args, device, amp)
            tok_s = step * args.batch * args.ctx / max(el, 1e-6)
            mem = torch.cuda.max_memory_allocated() / 1e9 if device == "cuda" else 0
            print(f"[{el/60:5.1f}/{args.minutos:.0f} min] paso {step:6d}  VRAM {mem:.1f} GB  "
                  f"pérdida {vl:.3f}  perplejidad {math.exp(vl):6.1f}  "
                  f"acierta 1ª sugerencia {a1*100:4.1f}%  en 3 sugerencias {a3*100:4.1f}%  "
                  f"({tok_s/1e3:.0f}k tok/s)", flush=True)
            historial.append({"min": round(el / 60, 2), "perdida": round(vl, 4),
                              "a1": round(a1 * 100, 2), "a3": round(a3 * 100, 2)})
            progreso(fase="entrenando", transcurrido=round(el / 60, 2), paso=step,
                     tok_s=round(tok_s), historial=historial,
                     ejemplos=ejemplos(model, words, display, device, args.ctx))
            if vl < best:
                best = vl
                torch.save({"model": model.state_dict(), "opt": opt.state_dict(), "cfg": cfg}, ckpt)
        if frac >= 1.0:
            break

    # el último punto también, aunque no sea el mejor en validación (al reajustar con datos nuevos
    # la validación mezclada puede no bajar nunca del punto de partida y se perdía todo lo aprendido)
    torch.save({"model": model.state_dict(), "opt": opt.state_dict(), "cfg": cfg},
               os.path.join(SALIDA, "checkpoint_final.pt"))
    st = torch.load(ckpt, map_location=device)
    model.load_state_dict(st["model"])
    export(model, cfg, os.path.join(SALIDA, MODELO))
    shutil.copy(os.path.join(DATOS, VOCAB), os.path.join(SALIDA, VOCAB))
    with open(os.path.join(SALIDA, "config.json"), "w", encoding="utf-8") as f:
        json.dump(cfg, f, indent=2)
    mb = os.path.getsize(os.path.join(SALIDA, MODELO)) / 1e6
    print(f"\nListo. Modelo exportado: {os.path.join(SALIDA, MODELO)} ({mb:.1f} MB)")
    print("Pruébalo con probar.bat")
    progreso(fase="terminado", tamano_mb=round(mb, 1))


if __name__ == "__main__":
    main()
