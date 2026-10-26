"""genmai's GGUF in Q8_0 from the weights its author publishes (genmai-310M v1.0.0, single precision): the metadata and the
tensors' order of the Q5_K_M that Ogura for the Mac ships, the values of model.safetensors. Every tensor is checked against
the Mac's one (the same within the rounding of Q5_K and Q6_K). With a fourth name, the same in single precision, too.

    genmai_q8.py <the Mac's Q5_K_M.gguf> <model.safetensors> <out-q8.gguf> [<out-f32.gguf>]   (stops when one is there)
"""
import hashlib
import json
import os
import re
import sys

import gguf
import numpy as np
from gguf import quants

shipped, source, out_q8 = sys.argv[1:4]
outs = [(out_q8, gguf.LlamaFileType.MOSTLY_Q8_0)] + [(out, gguf.LlamaFileType.ALL_F32) for out in sys.argv[4:5]]
for out, _ in outs:
    if os.path.exists(out):
        sys.exit(f"{out} is there already")
digest = hashlib.sha256(open(source, "rb").read()).hexdigest()
if digest != "d44679bed94faf1e8baa4edf7a4d0bc57c5664d8094afb7688feed98fc0f279b":
    sys.exit(f"not genmai-310M v1.0.0: {digest}")
blob = np.memmap(source, dtype=np.uint8, mode="r")
length = int.from_bytes(blob[:8].tobytes(), "little")
header = json.loads(blob[8:8 + length].tobytes())


def original(name):
    if name in ("token_embd.weight", "output.weight"):
        key = "wte.weight"
    elif name == "position_embd.weight":
        key = "wpe.weight"
    elif name.startswith("output_norm."):
        key = "ln_f." + name.split(".")[1]
    else:
        _, block, part, kind = re.fullmatch(r"(blk)\.(\d+)\.(\w+)\.(weight|bias)", name).groups()
        there = {"attn_norm": "ln_1", "attn_qkv": "attn.c_attn", "attn_output": "attn.c_proj", "ffn_norm": "ln_2",
                 "ffn_up": "mlp.c_fc", "ffn_down": "mlp.c_proj"}[part]
        key = f"h.{block}.{there}.{kind}"
    found = [k for k in header if k == key or k == "transformer." + key or (name == "output.weight" and k == "lm_head.weight")]
    entry = header[found[-1]]
    assert entry["dtype"] == "F32", entry
    start, end = entry["data_offsets"]
    values = blob[8 + length + start:8 + length + end].view(np.float32).reshape(entry["shape"])
    # GPT-2's Conv1D keeps its weights the other way round
    if re.search(r"(attn_qkv|attn_output|ffn_up|ffn_down)\.weight$", name):
        values = values.T
    return np.ascontiguousarray(values)


reader = gguf.GGUFReader(shipped)
quantized = (gguf.GGMLQuantizationType.Q5_K, gguf.GGMLQuantizationType.Q6_K)
architecture = reader.fields["general.architecture"].contents()
for out, kind_of_file in outs:
    writer = gguf.GGUFWriter(out, architecture)
    for name, field in reader.fields.items():
        if name.startswith("GGUF.") or name == "general.architecture":
            continue
        value = int(kind_of_file) if name == "general.file_type" else field.contents()
        kind = field.types[0]
        if kind == gguf.GGUFValueType.ARRAY:
            writer.add_key_value(name, value, kind, sub_type=field.types[-1])
        else:
            writer.add_key_value(name, value, kind)
    errors = []
    for tensor in reader.tensors:
        values = original(tensor.name)
        there = quants.dequantize(tensor.data, tensor.tensor_type)
        assert values.shape == there.shape, (tensor.name, values.shape, there.shape)
        if tensor.tensor_type in quantized:
            error = float(np.sqrt(np.mean((values - there) ** 2) / np.mean(values ** 2)))
            assert error < 0.05, (tensor.name, error)
            errors.append(error)
        else:
            assert np.array_equal(values, there), tensor.name
        if out == out_q8 and tensor.tensor_type in quantized:
            data = quants.quantize(values, gguf.GGMLQuantizationType.Q8_0)
            writer.add_tensor(tensor.name, data, raw_dtype=gguf.GGMLQuantizationType.Q8_0)
        else:
            writer.add_tensor(tensor.name, values, raw_dtype=gguf.GGMLQuantizationType.F32)
    writer.write_header_to_file()
    writer.write_kv_data_to_file()
    writer.write_tensors_to_file()
    writer.close()
    print(f"{out}: {len(reader.tensors)} tensors; the Mac's Q5_K and Q6_K weights are off by {min(errors):.4f} to {max(errors):.4f} (relative)")
