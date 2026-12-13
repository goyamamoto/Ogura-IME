"""Compares the ONNX model for whole readings (export_onnx_whole.py) with the PyTorch model it was exported from and
with the Mac's Core ML model (whole.mlmodelc; macOS only), on the readings of the Mac's evaluation records (jsonl: each
row's readings.readings[].text, with the score the Mac recorded as jw), each as it is and with "…" after it, as Core
asks for a text still being typed. ONNX gets the tokens as the Linux server gives them, Core ML 64 tokens with padding as
the Mac gives them; both cut a longer reading to its first token and its last 63. Prints how far the scores are apart,
and for the readings of the same keys whether the first one is the same. That the Core ML model is called as the Mac
calls it is checked against the recorded scores (each against the nearer of its two inputs; the Mac tokenizes in Swift,
which can differ from Python's on rare kana such as ゖ).

    compare_whole.py <tokenizer dir (the shipped one)> <whole.onnx> <whole.mlmodelc> <PyTorch model dir> <records.jsonl>...
"""
import json
import sys

import coremltools as ct
import numpy as np
import onnxruntime as ort
import torch
from tokenizers import Tokenizer
from transformers import AutoModelForSequenceClassification, AutoTokenizer

tokenizer_dir, onnx_path, core_path, torch_dir = sys.argv[1:5]
groups, recorded = [], {}
for path in sys.argv[5:]:
    for line in open(path, encoding="utf-8"):
        row = json.loads(line)
        for step in row.get("readings") or []:
            texts = [reading["text"] for reading in step.get("readings", []) if "jw" in reading]
            for reading in step.get("readings", []):
                if "jw" in reading:
                    recorded.setdefault(reading["text"], reading["jw"])
            if len(texts) > 1:
                groups.append(texts)
texts = sorted(set(recorded) | {text + "…" for text in recorded})
groups = sorted({tuple(g) for g in groups})
groups += [tuple(text + "…" for text in group) for group in groups]
shipped = Tokenizer.from_file(f"{tokenizer_dir}/tokenizer.json")
own = AutoTokenizer.from_pretrained(torch_dir)
pad = shipped.token_to_id("<pad>")


def tokens(text, by=None):
    ids = own(text)["input_ids"] if by else shipped.encode(text).ids
    return ids if len(ids) <= 64 else ids[:1] + ids[-63:]


options = ort.SessionOptions()
options.intra_op_num_threads = 4
session = ort.InferenceSession(onnx_path, options, providers=["CPUExecutionProvider"])
core = ct.models.CompiledMLModel(core_path, compute_units=ct.ComputeUnit.CPU_AND_NE)
model = AutoModelForSequenceClassification.from_pretrained(torch_dir, attn_implementation="eager", dtype=torch.float32).eval()
scores = {name: {} for name in ("onnx", "torch", "coreml")}
differently = 0
with torch.no_grad():
    for text in texts:
        ids = tokens(text)
        differently += ids != tokens(text, by=own)
        array = np.array([ids], dtype=np.int64)
        scores["onnx"][text] = float(session.run(["score"], {"input_ids": array, "attention_mask": np.ones_like(array)})[0][0])
        scores["torch"][text] = float(model(input_ids=torch.tensor([ids]), attention_mask=torch.ones(1, len(ids), dtype=torch.long)).logits[0, 0])
        fixed = np.full((1, 64), pad, dtype=np.int32)
        mask = np.zeros((1, 64), dtype=np.int32)
        fixed[0, :len(ids)] = ids
        mask[0, :len(ids)] = 1
        scores["coreml"][text] = float(np.ravel(core.predict({"input_ids": fixed, "attention_mask": mask})["score"])[0])
values = [scores["onnx"][t] for t in texts]
print(f"{len(texts)} readings ({len(groups)} distinct groups of readings of the same keys); tokens differ between the shipped tokenizer and the model's own: {differently}")
print(f"ONNX scores from {min(values):.2f} to {max(values):.2f} (standard deviation {np.std(values):.2f})")
for other in ("torch", "coreml"):
    apart = np.array([abs(scores["onnx"][t] - scores[other][t]) for t in texts])
    first = sum(max(g, key=lambda t: scores["onnx"][t]) == max(g, key=lambda t: scores[other][t]) for g in groups)
    print(f"|ONNX - {other}|: mean {apart.mean():.4f}, 99th percentile {np.percentile(apart, 99):.4f}, largest {apart.max():.4f}; the same first reading in {first} of {len(groups)} groups")
apart = np.array([min(abs(scores["coreml"][t] - jw), abs(scores["coreml"][t + "…"] - jw)) for t, jw in recorded.items()])
going = sum(abs(scores["coreml"][t + "…"] - jw) < abs(scores["coreml"][t] - jw) for t, jw in recorded.items())
print(f"|Core ML here - recorded| ({len(recorded)} recorded, {going} nearer with …): mean {apart.mean():.4f}, largest {apart.max():.4f}, over 0.5 in {int((apart > 0.5).sum())}")
for text, jw in sorted(recorded.items(), key=lambda item: -min(abs(scores["coreml"][item[0]] - item[1]), abs(scores["coreml"][item[0] + "…"] - item[1])))[:5]:
    print(f"  recorded {jw:.3f}, Core ML here {scores['coreml'][text]:.3f} ({scores['coreml'][text + '…']:.3f} with …), ONNX {scores['onnx'][text]:.3f}, {len(tokens(text))} tokens: {text}")
