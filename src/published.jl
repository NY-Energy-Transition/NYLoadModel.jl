# The networks and load series published as lazy artifacts of NYLoadModel.jl's GitHub releases (Artifacts.toml).

const ARTIFACTS_TOML = joinpath(dirname(@__DIR__), "Artifacts.toml")

"""
    published_path(name) -> String

Folder of the published artifact `name`, downloading it from NYLoadModel.jl's GitHub release on first use. The names
are the entries of the package's `Artifacts.toml`: `ny_networks` and `neighbor_networks` (the networks, as
`load_model` reads them; `neighbor_networks` also holds PJM_East's share, `pjm_share.json`, which `load_share` reads),
`ny_load_historical` (New York's series for TGW's historical weather years) and `neighbor_load_<experiment>` (the
neighbors' series for one TGW experiment, for example `neighbor_load_rcp85hotter_2060_2099`, with PJM split between
PJM_East and PJM_Rest). Each folder's NOTICE.md gives its sources, their terms and the commit and
settings that produced it.
"""
function published_path(name::AbstractString)
    Artifacts.artifact_meta(name, ARTIFACTS_TOML) === nothing &&
        throw(ArgumentError("$name is not in $ARTIFACTS_TOML; the published artifacts are " *
                            join(published_names(), ", ")))
    return @artifact_str(name)
end

"The names of the published artifacts, sorted."
published_names() = sort!(collect(keys(Artifacts.load_artifacts_toml(ARTIFACTS_TOML))))
