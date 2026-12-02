module FactoryLibrarySet

using Pkg

const PACKAGE_UUIDS = Dict(
    "BenchmarkTools" => "6e4b80f9-dd63-53aa-95a3-0cdb28fa8baf",
    "CSV" => "336ed68f-0bac-5ca0-87d4-7b16caf5d00b",
    "CategoricalArrays" => "324d7699-5711-5eae-9e2f-1d82baa6b597",
    "DataFrames" => "a93c6f00-e57d-5684-b7b6-d8193f3e46c0",
    "DataStructures" => "864edb3b-99cc-5e75-8d2d-829cb0a9cfe8",
    "Distances" => "b4f34e82-e78d-54a5-968a-f98e89d6e8f7",
    "FiniteDiff" => "6a86dc24-6348-571c-b903-95158fe2bd41",
    "FFTW" => "7a1cc6ca-52ef-59f5-83cd-3a7055c09341",
    "Graphs" => "86223c79-3864-5bf0-83f7-82e725a168b6",
    "Interpolations" => "a98d9a8b-a2ab-59e6-89dd-64a1c18fca59",
    "JSON" => "682c06a0-de6a-54ab-a142-c8b1cf79cde6",
    "JLLWrappers" => "692b3bcd-3c85-4b1f-b108-f13ce0eb3210",
    "PrettyTables" => "08abe8d2-0d0c-5749-adfa-8a2ac140af0d",
    "QuadGK" => "1fd47b50-473d-5c70-9696-f719f8f3bcdc",
    "Roots" => "f2b01f46-fcfa-551c-844a-d8ac1e96c665",
    "StaticArrays" => "90137ffa-7385-5640-81b9-e52037218182",
    "StableRNGs" => "860ef19b-820b-49d6-a774-d7a799459cd3",
    "StatsBase" => "2913bbd2-ae8a-5f71-8c99-4fb6c76f3a91",
    "Tables" => "bd369af6-aec1-5ad0-b16a-f7cc5008161c",
    "Unitful" => "1986cc42-f94f-5a68-af5c-568840ba703d",
    "Zlib_jll" => "83775a58-1f1d-513f-b197-d71354ab007a",
    "oneTBB_jll" => "1317d2d5-d96f-522e-a858-c73665f53c3e",
)

const PACKAGE_VERSIONS = Dict(
    "BenchmarkTools" => v"1.8.0",
    "CSV" => v"1.3.0",
    "CategoricalArrays" => v"1.1.1",
    "DataFrames" => v"1.8.3",
    "DataStructures" => v"0.19.7",
    "Distances" => v"0.10.12",
    "FiniteDiff" => v"2.33.0",
    "FFTW" => v"1.10.0",
    "Graphs" => v"1.15.0",
    "Interpolations" => v"0.16.3",
    "JSON" => v"1.13.4",
    "JLLWrappers" => v"1.8.2",
    "PrettyTables" => v"3.5.1",
    "QuadGK" => v"2.11.3",
    "Roots" => v"3.0.15",
    "StaticArrays" => v"1.9.25",
    "StableRNGs" => v"1.1.0",
    "StatsBase" => v"0.34.14",
    "Tables" => v"1.14.0",
    "Unitful" => v"1.29.0",
    "Zlib_jll" => v"1.3.1+2",
    "oneTBB_jll" => v"2023.1.0+0",
)

function add!(; names=collect(keys(PACKAGE_VERSIONS)))
    requested = sort!(unique!(String.(collect(names))))
    unknown = setdiff(requested, collect(keys(PACKAGE_VERSIONS)))
    isempty(unknown) || error("unknown factory packages requested: $(join(unknown, ", "))")
    Pkg.add([
        Pkg.PackageSpec(
            name=name,
            uuid=Base.UUID(PACKAGE_UUIDS[name]),
            version=PACKAGE_VERSIONS[name],
        ) for name in requested
    ])
    return nothing
end

function assert_project(path::String=Base.active_project())
    project = Pkg.Types.read_project(path)
    Dict(name => string(uuid) for (name, uuid) in project.deps) == PACKAGE_UUIDS ||
        error("factory Project.toml dependencies differ from FactorySet.jl")
    return nothing
end

function assert_versions(deps=Pkg.dependencies(); names=keys(PACKAGE_VERSIONS))
    installed = Dict(info.name => info.version for info in values(deps))
    for name in names
        expected = PACKAGE_VERSIONS[name]
        actual = get(installed, name, nothing)
        actual == expected || error("factory resolved $name $actual, expected $expected")
    end
    return nothing
end

end # module FactoryLibrarySet
