"""Stores an ONNX model's single-precision weights in half precision, cast back when the model is loaded: half the file,
the same scores when the weights came from half precision (restore_from_coreml.py's do).

    halve_weights.py <in.onnx> <out.onnx>
"""
import sys

import numpy as np
import onnx
from onnx import TensorProto, helper, numpy_helper

model = onnx.load(sys.argv[1])
graph = model.graph
casts, kept, changed = [], [], 0
for initializer in graph.initializer:
    if initializer.data_type != TensorProto.FLOAT or np.prod(initializer.dims) < 1024:
        kept.append(initializer)
        continue
    values = numpy_helper.to_array(initializer)
    half = values.astype(np.float16)
    if not np.array_equal(half.astype(np.float32), values):
        kept.append(initializer)
        continue
    kept.append(numpy_helper.from_array(half, initializer.name + "_half"))
    casts.append(helper.make_node("Cast", [initializer.name + "_half"], [initializer.name], to=TensorProto.FLOAT))
    changed += 1
del graph.initializer[:]
graph.initializer.extend(kept)
nodes = list(graph.node)
del graph.node[:]
graph.node.extend(casts + nodes)
onnx.checker.check_model(model)
onnx.save(model, sys.argv[2])
print(f"{changed} weights in half precision")
