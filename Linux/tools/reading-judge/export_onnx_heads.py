"""Exports the reading judge with its two heads to ONNX, as the Mac's Core ML model has them (Ogura/Resources/
ReadingJudge): the shipped judge's restored weights frozen, and two trained branches over them (branch.py), each giving
the frozen score plus the part of its difference beyond tau:
  "score"        the first branch (d1), for every comparison of the naturalness checks
  "score_alone"  the second branch (u1, the capital head), for the comparisons made only because of it
Token ids of any length up to the model's, the scores as logits, in single precision. The branches' weights are rounded
to half precision first, as the Core ML model stores them, so halve_weights.py stores them in half precision too.

    export_onnx_heads.py <restored model dir> <first branch dir> <second branch dir> <out.onnx>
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

model_dir, first_dir, second_dir, out = sys.argv[1:5]
base = AutoModelForSequenceClassification.from_pretrained(model_dir, attn_implementation="eager", torch_dtype=torch.float32).eval()
tokenizer = AutoTokenizer.from_pretrained(model_dir)
branches = []
for folder in (first_dir, second_dir):
    settings = json.load(open(os.path.join(folder, "branch.json")))
    branch = Branched(base, settings["layers"], settings["tau"]).eval()
    state = torch.load(os.path.join(folder, "branch.pt"), map_location="cpu")
    missing = branch.load_state_dict(state, strict=False)
    assert not missing.unexpected_keys and all(k.startswith("base.") for k in missing.missing_keys), missing
    with torch.no_grad():
        for parameter in branch.trained():
            parameter.copy_(parameter.half().float())
    branches.append(branch)


class Heads(torch.nn.Module):
    """Both heads over one run of the frozen layers"""

    def __init__(self, first, second):
        super().__init__()
        self.first, self.second = first, second

    def forward(self, input_ids, attention_mask):
        base = self.first.base
        model = base.model
        mask, window = model._update_attention_mask(attention_mask, output_attentions=False)
        positions = torch.arange(input_ids.shape[1], device=input_ids.device).unsqueeze(0)
        hidden = model.embeddings(input_ids=input_ids)
        forked = {}
        for index, layer in enumerate(model.layers):
            if index in (self.first.fork, self.second.fork):
                forked[index] = hidden
            hidden = layer(hidden, attention_mask=mask, sliding_window_mask=window, position_ids=positions)[0]
        frozen = base.classifier(base.head(model.final_norm(hidden)[:, 0]))[:, 0]
        scores = []
        for branch in (self.first, self.second):
            hidden = forked[branch.fork]
            for layer in branch.layers:
                hidden = layer(hidden, attention_mask=mask, sliding_window_mask=window, position_ids=positions)[0]
            r = branch.classifier(branch.head(branch.final_norm(hidden)[:, 0]))[:, 0] - frozen
            scores.append(frozen + (r - torch.clamp(r, -branch.tau, branch.tau)))
        return scores[0], scores[1]


heads = Heads(*branches).eval()
encoded = tokenizer(["tokenをおくってください", "とけんをおくってください"], padding=True, return_tensors="pt")
with torch.no_grad():
    torch.onnx.export(
        heads, (encoded["input_ids"], encoded["attention_mask"]), out,
        input_names=["input_ids", "attention_mask"], output_names=["score", "score_alone"],
        dynamic_axes={"input_ids": {0: "batch", 1: "length"}, "attention_mask": {0: "batch", 1: "length"}, "score": {0: "batch"}, "score_alone": {0: "batch"}},
        opset_version=17, dynamo=False,
    )
print("saved", out, "pad id", tokenizer.pad_token_id)
