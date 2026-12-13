"""Weights from scikit-learn's MLPRegressor after training from set starting weights on batches in a set order, for
the Julia port's optimizer check (compare_optimizer.jl).

Usage, from the repository root:
    uv run --project python test/parity/write_optimizer_python.py <output file (.json)>
For networks with one output and with three, the script draws inputs, targets of a few hundred MW and starting
weights, then trains scikit-learn's network with ny_load_model's settings for ten epochs. It trains with partial_fit,
which passes over the rows in order (shuffle=False) in batches of 200 and does no early stopping. It writes the inputs,
targets and starting weights, and the weights after the first and the last epoch.
"""
import json
import sys

import numpy as np
import sklearn
from sklearn.neural_network import MLPRegressor

from ny_load_model import networks

EPOCHS = 10
N_HOURS, N_INPUTS = 1050, 7                 # 1,050 rows: five batches of 200 and one of 50

rng = np.random.default_rng(20261212)
cases = []
for n_out in (1, 3):
    Z = rng.standard_normal((N_HOURS, N_INPUTS))
    Y = np.column_stack([300 + 500 * np.sin(Z[:, 0]) + 100 * Z[:, 1] * Z[:, 2] + 50 * k * Z[:, 3] for k in range(n_out)])
    sizes = [N_INPUTS, *networks.HIDDEN, n_out]
    bounds = [np.sqrt(6 / (i + o)) for i, o in zip(sizes[:-1], sizes[1:])]
    W0 = [rng.uniform(-b, b, (i, o)) for i, o, b in zip(sizes[:-1], sizes[1:], bounds)]
    b0 = [rng.uniform(-b, b, o) for o, b in zip(sizes[1:], bounds)]
    y = Y.ravel() if n_out == 1 else Y      # as networks.Ensemble.fit passes one target
    m = MLPRegressor(hidden_layer_sizes=networks.HIDDEN, shuffle=False, max_iter=1)
    m.partial_fit(Z[:2], y[:2])             # sets up the network's attributes
    m.coefs_ = [W.copy() for W in W0]
    m.intercepts_ = [b.copy() for b in b0]
    del m._optimizer                        # so the next partial_fit starts a new Adam on these weights
    after = {}
    for epoch in range(1, EPOCHS + 1):
        m.partial_fit(Z, y)
        if epoch in (1, EPOCHS):
            after[str(epoch)] = dict(weights=[W.tolist() for W in m.coefs_], biases=[b.tolist() for b in m.intercepts_])
    cases.append(dict(inputs=Z.tolist(), targets=Y.tolist(), weights=[W.tolist() for W in W0],
                      biases=[b.tolist() for b in b0], after=after))
    print(f"{n_out} output(s): loss after {EPOCHS} epochs {m.loss_:.6g}")
with open(sys.argv[1], "w") as f:
    json.dump(dict(sklearn=sklearn.__version__, batch_size=200, epochs=EPOCHS, cases=cases), f)
