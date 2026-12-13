# Checks that the Julia trainer updates a network's weights as scikit-learn does: from the starting weights and on the
# batches that test/parity/write_optimizer_python.py used, the weights after the first and the last epoch should agree
# with scikit-learn's to rounding error. Training also draws random numbers (starting weights, the validation hours
# and the batch order), which differ between the languages; this check leaves those out.
#
# Usage, from the repository root:
#     uv run --project python test/parity/write_optimizer_python.py <reference file>
#     julia --project=. test/parity/compare_optimizer.jl <reference file>
using JSON, Printf, NYLoadModel
const N = NYLoadModel

rows(x) = permutedims(reduce(hcat, [Float64.(r) for r in x]))       # a list of rows as a matrix
network(d) = N.Network([rows(W) for W in d["weights"]], [Float64.(b) for b in d["biases"]])

ref = JSON.parsefile(ARGS[1])
println("reference from scikit-learn ", ref["sklearn"])
failed = false
for case in ref["cases"]
    Z, Y = rows(case["inputs"]), rows(case["targets"])
    Zt, Yt = permutedims(Z), permutedims(Y)
    start = network(case)
    model = N.mlp(size(Z, 2), size(Y, 2))
    state = N.train_state(model, N.lux_parameters(start))
    for epoch in 1:ref["epochs"]
        state = N.train_epoch(state, Zt, Yt, 1:size(Z, 1), ref["batch_size"])
        haskey(case["after"], string(epoch)) || continue
        expected, got = network(case["after"][string(epoch)]), N.to_network(state.parameters)
        diff = maximum(maximum(abs.(g .- e)) for (g, e) in
                       zip([got.weights; got.biases], [expected.weights; expected.biases]))
        moved = maximum(maximum(abs.(e .- s)) for (e, s) in
                        zip([expected.weights; expected.biases], [start.weights; start.biases]))
        ok = diff < 1e-9 * moved
        global failed |= !ok
        @printf("%d output(s), epoch %2d: largest weight change %.3g, largest difference from scikit-learn %.3g  %s\n",
                size(Y, 2), epoch, moved, diff, ok ? "ok" : "FAILED")
    end
end
failed && exit(1)
