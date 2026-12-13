# Checks the Julia port's whole training procedure against scikit-learn's: from the random draws that
# test/parity/write_training_replay_python.py recorded while scikit-learn trained (starting weights, training and
# validation rows, each epoch's order of the training rows), fit_early_stopping should run as many epochs, reach the
# same best validation R² and keep the same network, to rounding error. compare_optimizer.jl checks the updates alone.
#
# Usage, from the repository root:
#     uv run --project python test/parity/write_training_replay_python.py <record file> [training command and options]
#     julia --project=. test/parity/compare_training_replay.jl <record file>
# The record is of synthetic data or, given the arguments of a training command, of the networks it trains.
using JSON, Printf, NYLoadModel
const N = NYLoadModel

rows(x) = permutedims(reduce(hcat, [Float64.(r) for r in x]))       # a list of rows as a matrix
network(d) = N.Network([rows(W) for W in d["weights"]], [Float64.(b) for b in d["biases"]])
largest_difference(a, b) = maximum(maximum(abs.(x .- y)) for (x, y) in zip([a.weights; a.biases], [b.weights; b.biases]))

ref = JSON.parsefile(ARGS[1])
println("record from scikit-learn ", ref["sklearn"])
failed = false
for case in ref["cases"], run in case["runs"]
    Z, Y = rows(case["inputs"]), rows(case["targets"])
    train, val = Int.(run["train"]) .+ 1, Int.(run["val"]) .+ 1
    orders, epoch = run["orders"], Ref(0)
    next_order = function ()
        epoch[] += 1
        epoch[] <= length(orders) || error("Julia trained past scikit-learn's $(length(orders)) epochs")
        return train[Int.(orders[epoch[]]) .+ 1]
    end
    net, epochs, score = N.fit_early_stopping(Z, Y, network(run), train, val, next_order)
    d = largest_difference(net, network(run["result"]))
    ok = epochs == run["epochs"] && abs(score - run["best_score"]) < 1e-9 && d < 1e-8
    global failed |= !ok
    @printf("%d output(s), seed %d: %d epochs (scikit-learn %d), best R² %.10f (%.10f), largest weight difference %.3g  %s\n",
            size(Y, 2), run["seed"], epochs, run["epochs"], score, run["best_score"], d, ok ? "ok" : "FAILED")
end
failed && exit(1)
