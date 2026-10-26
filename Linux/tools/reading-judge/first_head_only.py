"""The two-head judge with only its first output ("score"): what the server runs when the model has no capital head,
for comparing with and without it. Usage: first_head_only.py <judge.onnx> <out.onnx>"""
import sys

import onnx

model = onnx.load(sys.argv[1])
kept = [output for output in model.graph.output if output.name == "score"]
del model.graph.output[:]
model.graph.output.extend(kept)
onnx.checker.check_model(model)
onnx.save(model, sys.argv[2])
print("outputs:", [output.name for output in model.graph.output])
