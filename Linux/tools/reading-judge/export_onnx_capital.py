"""Exports the reading judge to ONNX with the capital head as a model of its own, as the Mac has them in two Core ML
models (Ogura/Resources/ReadingJudge: model.mlmodelc and capital.mlmodelc):
  "score"        the shipped judge's restored weights frozen and the first trained branch over them (d1, branch.py):
                 the frozen score plus the part of the branch's difference beyond tau, for every comparison of the
                 naturalness checks
  "score_alone"  the capital head: the pretrained reranker fine-tuned whole on readings with a capital, its score
                 times a constant, for the comparisons made because of it
Token ids of any length up to the model's, the scores as logits, in single precision. The branch's and the capital
model's weights are rounded to half precision first, as the Core ML models store them, so halve_weights.py stores
them in half precision too.

    export_onnx_capital.py <restored model dir> <first branch dir> <capital model dir> <scale> <out.onnx>
    (a branch dir holds branch.pt and branch.json: layers, tau)
"""
import json
import os
import sys

import torch
from transformers import AutoModelForSequenceClassification, AutoTokenizer

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from branch import Branched  # noqa: E402

model_dir, first_dir, capital_dir, scale, out = sys.argv[1], sys.argv[2], sys.argv[3], float(sys.argv[4]), sys.argv[5]
base = AutoModelForSequenceClassification.from_pretrained(model_dir, attn_implementation="eager", torch_dtype=torch.float32).eval()
tokenizer = AutoTokenizer.from_pretrained(model_dir)
settings = json.load(open(os.path.join(first_dir, "branch.json")))
first = Branched(base, settings["layers"], settings["tau"]).eval()
missing = first.load_state_dict(torch.load(os.path.join(first_dir, "branch.pt"), map_location="cpu"), strict=False)
assert not missing.unexpected_keys and all(k.startswith("base.") for k in missing.missing_keys), missing
capital = AutoModelForSequenceClassification.from_pretrained(capital_dir, attn_implementation="eager", torch_dtype=torch.float32).eval()
with torch.no_grad():
    for parameter in list(first.trained()) + list(capital.parameters()):
        parameter.copy_(parameter.half().float())


def encoded(model, input_ids, attention_mask, fork=None):
    """The hidden states after `model`'s layers, and those before layer `fork` when given"""
    mask, window = model._update_attention_mask(attention_mask, output_attentions=False)
    positions = torch.arange(input_ids.shape[1], device=input_ids.device).unsqueeze(0)
    hidden = model.embeddings(input_ids=input_ids)
    forked = None
    for index, layer in enumerate(model.layers):
        if index == fork:
            forked = hidden
        hidden = layer(hidden, attention_mask=mask, sliding_window_mask=window, position_ids=positions)[0]
    return hidden, forked, (mask, window, positions)


class Judge(torch.nn.Module):
    """The first branch over the frozen layers, and the capital model beside them"""

    def __init__(self, first, capital, scale):
        super().__init__()
        self.first, self.capital, self.scale = first, capital, scale

    def forward(self, input_ids, attention_mask):
        base = self.first.base
        hidden, forked, (mask, window, positions) = encoded(base.model, input_ids, attention_mask, fork=self.first.fork)
        frozen = base.classifier(base.head(base.model.final_norm(hidden)[:, 0]))[:, 0]
        hidden = forked
        for layer in self.first.layers:
            hidden = layer(hidden, attention_mask=mask, sliding_window_mask=window, position_ids=positions)[0]
        r = self.first.classifier(self.first.head(self.first.final_norm(hidden)[:, 0]))[:, 0] - frozen
        score = frozen + (r - torch.clamp(r, -self.first.tau, self.first.tau))
        hidden, _, _ = encoded(self.capital.model, input_ids, attention_mask)
        alone = self.capital.classifier(self.capital.head(self.capital.model.final_norm(hidden)[:, 0]))[:, 0] * self.scale
        return score, alone


judge = Judge(first, capital, scale).eval()
sample = tokenizer(["tokenをおくってください", "AがたさんのけつえきがたはAがたです。"], padding=True, return_tensors="pt")
with torch.no_grad():
    by_hand = judge(sample["input_ids"], sample["attention_mask"])[1]
    by_model = capital(**sample).logits[:, 0] * scale
    assert torch.allclose(by_hand, by_model, atol=1e-4), (by_hand, by_model)
    torch.onnx.export(
        judge, (sample["input_ids"], sample["attention_mask"]), out,
        input_names=["input_ids", "attention_mask"], output_names=["score", "score_alone"],
        dynamic_axes={"input_ids": {0: "batch", 1: "length"}, "attention_mask": {0: "batch", 1: "length"}, "score": {0: "batch"}, "score_alone": {0: "batch"}},
        opset_version=17, dynamo=False,
    )
print("saved", out, "first", settings["layers"], settings["tau"], "capital", capital_dir, "scale", scale, "pad id", tokenizer.pad_token_id)
