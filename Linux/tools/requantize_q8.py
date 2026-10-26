"""Writes a GGUF model again with its quantized weights in Q8_0: the values change only by Q8_0's rounding (Q5_K and Q6_K
weights are read as they are used), and llama.cpp has much faster products for Q8_0 on a processor.

    requantize_q8.py <in.gguf> <out.gguf>        (stops when <out.gguf> is there already)
"""
import os
import sys

import gguf
import numpy as np
from gguf import quants

source, out = sys.argv[1:3]
if os.path.exists(out):
    sys.exit(f"{out} is there already")
reader = gguf.GGUFReader(source)
architecture = reader.fields["general.architecture"].contents()
writer = gguf.GGUFWriter(out, architecture)
for name, field in reader.fields.items():
    if name.startswith("GGUF.") or name == "general.architecture":
        continue
    value = field.contents()
    if name == "general.file_type":
        value = int(gguf.LlamaFileType.MOSTLY_Q8_0)
    kind = field.types[0]
    if kind == gguf.GGUFValueType.ARRAY:
        writer.add_key_value(name, value, kind, sub_type=field.types[-1])
    else:
        writer.add_key_value(name, value, kind)
changed, worst = 0, 0.0
for tensor in reader.tensors:
    data = tensor.data
    if tensor.tensor_type in (gguf.GGMLQuantizationType.Q5_K, gguf.GGMLQuantizationType.Q6_K):
        values = quants.dequantize(data, tensor.tensor_type)
        data = quants.quantize(values, gguf.GGMLQuantizationType.Q8_0)
        again = quants.dequantize(data, gguf.GGMLQuantizationType.Q8_0)
        worst = max(worst, float(np.abs(again - values).max() / max(np.abs(values).max(), 1e-12)))
        writer.add_tensor(tensor.name, data, raw_dtype=gguf.GGMLQuantizationType.Q8_0)
        changed += 1
    else:
        writer.add_tensor(tensor.name, data, raw_dtype=tensor.tensor_type)
writer.write_header_to_file()
writer.write_kv_data_to_file()
writer.write_tensors_to_file()
writer.close()
print(f"{changed} tensors in Q8_0; the largest change of a weight is {worst:.5f} of its tensor's largest")
