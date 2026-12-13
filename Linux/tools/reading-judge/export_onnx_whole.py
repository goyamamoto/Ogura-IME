"""Exports the reading judge's model for whole readings (see ReadingJudge.wholeScores in Core and the Mac's
Ogura/Resources/ReadingJudge/README.md) to ONNX, as a file of its own beside judge.onnx, as the Mac has it beside the
other two models (whole.mlmodelc):
  "score"  the model's one logit for the reading, in single precision
Token ids of any length up to the model's (the server cuts them to 64 as the Mac does). The weights are rounded to half
precision first, as the Core ML model stores them, so halve_weights.py stores them in half precision too.

A file of its own, not a third output of judge.onnx: ONNX Runtime runs every node of a model whichever outputs are asked
for, so a third model in judge.onnx would run with every score the naturalness checks ask for.

    export_onnx_whole.py <whole-reading model dir (Hugging Face, with its tokenizer)> <out.onnx>
"""
import sys

import torch
from transformers import AutoModelForSequenceClassification, AutoTokenizer

model_dir, out = sys.argv[1], sys.argv[2]
model = AutoModelForSequenceClassification.from_pretrained(model_dir, attn_implementation="eager", torch_dtype=torch.float32).eval()
tokenizer = AutoTokenizer.from_pretrained(model_dir)
with torch.no_grad():
    for parameter in model.parameters():
        parameter.copy_(parameter.half().float())


class Score(torch.nn.Module):
    """The model's logit"""

    def __init__(self, inner):
        super().__init__()
        self.inner = inner

    def forward(self, input_ids, attention_mask):
        return self.inner(input_ids=input_ids, attention_mask=attention_mask).logits[:, 0]


score = Score(model).eval()
sample = tokenizer(["tokenをおくってください", "あん2ですすめましょう"], padding=True, return_tensors="pt")
with torch.no_grad():
    torch.onnx.export(
        score, (sample["input_ids"], sample["attention_mask"]), out,
        input_names=["input_ids", "attention_mask"], output_names=["score"],
        dynamic_axes={"input_ids": {0: "batch", 1: "length"}, "attention_mask": {0: "batch", 1: "length"}, "score": {0: "batch"}},
        opset_version=17, dynamo=False,
    )
print("saved", out, "from", model_dir, "pad id", tokenizer.pad_token_id)
