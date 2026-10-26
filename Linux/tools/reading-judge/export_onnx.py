"""Exports the reading judge to ONNX: token ids of any length up to the model's, the raw score (logit) as "score", in
single precision (the shipped Core ML model is in fp16; the weights are the same).

    export_onnx.py <model dir (restore_from_coreml.py's output)> <out.onnx>
"""
import sys

import torch
from transformers import AutoModelForSequenceClassification, AutoTokenizer

model_dir, out = sys.argv[1:3]
model = AutoModelForSequenceClassification.from_pretrained(model_dir, attn_implementation="eager", torch_dtype=torch.float32).eval()
tokenizer = AutoTokenizer.from_pretrained(model_dir)


class Score(torch.nn.Module):
    def __init__(self, inner):
        super().__init__()
        self.inner = inner

    def forward(self, input_ids, attention_mask):
        return self.inner(input_ids=input_ids, attention_mask=attention_mask).logits[:, 0]


encoded = tokenizer(["tokenをおくってください", "とけんをおくってください"], padding=True, return_tensors="pt")
torch.onnx.export(
    Score(model).eval(), (encoded["input_ids"], encoded["attention_mask"]), out,
    input_names=["input_ids", "attention_mask"], output_names=["score"],
    dynamic_axes={"input_ids": {0: "batch", 1: "length"}, "attention_mask": {0: "batch", 1: "length"}, "score": {0: "batch"}},
    opset_version=17, dynamo=False,
)
print("saved", out, "pad id", tokenizer.pad_token_id)
