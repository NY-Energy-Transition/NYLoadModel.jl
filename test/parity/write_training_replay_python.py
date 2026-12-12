"""A record of scikit-learn's training, for the Julia port's check of the whole training procedure
(compare_training_replay.jl).

Usage, from the repository root:
    uv run python test/parity/write_training_replay_python.py <output file (.json)>
For networks with one output and with three, on synthetic standardized inputs and targets of a few hundred MW, the
script trains scikit-learn's MLPRegressor as ny_load_model does (early stopping included) with seeds 0 and 1. The
training is scikit-learn's own; the script only records its random draws: the starting weights, the training and
validation rows, and each epoch's order of the training rows. It writes the data, the draws, and the network that
scikit-learn keeps, with the number of epochs and the best validation score.
"""
import json
import sys

import numpy as np
import sklearn
from sklearn.neural_network import MLPRegressor
from sklearn.neural_network import _multilayer_perceptron as mlp

from ny_load_model import networks

N_HOURS, N_INPUTS = 4000, 8
record = {}
split, shuffle, initialize = mlp.train_test_split, mlp.shuffle, MLPRegressor._initialize


def recorded_split(X, y, **kwargs):
    """Split the row numbers with scikit-learn's arguments and random state, which draws the same rows as splitting
    X and y, and record them."""
    train, val = split(np.arange(X.shape[0]), **kwargs)
    record["train"], record["val"] = train, val
    return X[train], X[val], y[train], y[val]


def recorded_shuffle(a, random_state=None):
    out = shuffle(a, random_state=random_state)
    record["orders"].append(out.copy())
    return out


def recorded_initialize(self, *args, **kwargs):
    initialize(self, *args, **kwargs)
    record["weights"] = [W.tolist() for W in self.coefs_]
    record["biases"] = [b.tolist() for b in self.intercepts_]


mlp.train_test_split, mlp.shuffle, MLPRegressor._initialize = recorded_split, recorded_shuffle, recorded_initialize

rng = np.random.default_rng(20261212)
cases = []
for n_out in (1, 3):
    Z = rng.standard_normal((N_HOURS, N_INPUTS))
    Y = (300 + 500 * np.sin(Z[:, :1]) + 100 * Z[:, 1:2] * Z[:, 2:3] + 30 * Z[:, 3:4] ** 2
         + 50 * np.arange(n_out) * Z[:, 4:5] + rng.normal(0, 40, (N_HOURS, n_out)))
    y = Y.ravel() if n_out == 1 else Y          # as networks.Ensemble.fit passes one target
    runs = []
    for seed in (0, 1):
        record.clear()
        record["orders"] = []
        m = MLPRegressor(hidden_layer_sizes=networks.HIDDEN, early_stopping=True, max_iter=networks.MAX_ITER,
                         random_state=seed).fit(Z, y)
        runs.append(dict(seed=seed, weights=record["weights"], biases=record["biases"],
                         train=record["train"].tolist(), val=record["val"].tolist(),
                         orders=[o.tolist() for o in record["orders"]], epochs=m.n_iter_,
                         best_score=m.best_validation_score_,
                         result=dict(weights=[W.tolist() for W in m.coefs_], biases=[b.tolist() for b in m.intercepts_])))
        print(f"{n_out} output(s), seed {seed}: {m.n_iter_} epochs, best validation R² {m.best_validation_score_:.6f}")
    cases.append(dict(inputs=Z.tolist(), targets=Y.tolist(), runs=runs))
with open(sys.argv[1], "w") as f:
    json.dump(dict(sklearn=sklearn.__version__, cases=cases), f)
