"""nrvc - NeuralRV neural-network compiler (ONNX float -> int8 PTQ -> C99 calling sw/nrv_nn)."""
from .api import compile_model, load_qgraph, model_stats  # noqa: F401
from . import golden, qmath  # noqa: F401
__version__ = "0.2.0"
