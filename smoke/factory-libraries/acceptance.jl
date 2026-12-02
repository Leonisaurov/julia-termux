using DataFrames
using BenchmarkTools
using CSV
using CategoricalArrays
using Distances
using DataStructures
using FiniteDiff
using FFTW
using Graphs
using Interpolations
using JSON
using Libdl
using LinearAlgebra
using Pkg
using PrettyTables
using QuadGK
using Roots
using StaticArrays
using StableRNGs
using StatsBase
using Tables
using Unitful
using Zlib_jll
using oneTBB_jll

const FACTORY_PACKAGES = Pkg.dependencies()

include(joinpath(@__DIR__, "FactorySet.jl"))

platform = Base.BinaryPlatforms.HostPlatform()
@assert platform.tags["libc"] == "bionic" "expected Termux/Bionic; got $platform"

FactoryLibrarySet.assert_project()
FactoryLibrarySet.assert_versions(FACTORY_PACKAGES)
println("PASS: pinned factory package versions ($(length(FactoryLibrarySet.PACKAGE_VERSIONS)) roots)")

# Exercise a compact, common Julia package base: JSON serialization, static
# arrays, descriptive statistics, physical units, data frames, and root finding.
record = JSON.parse("{\"samples\":[1,2,3],\"label\":\"termux\"}")
@assert record["samples"] == [1, 2, 3]
@assert JSON.parse(JSON.json(record)) == record

v = SVector(1.0, 2.0, 3.0)
@assert dot(v, v) == 14.0

table = DataFrame(group=["a", "b", "a"], value=[1.0, 2.0, 3.0])
@assert nrow(table) == 3
@assert StatsBase.mean(table.value) == 2.0
@assert StatsBase.countmap(table.group)["a"] == 2

distance = 3u"m" + 20u"cm"
@assert ustrip(u"m", distance) ≈ 3.2

root = Roots.find_zero(x -> x^2 - 2, 1.0)
@assert isapprox(root, sqrt(2); rtol=1e-10)
println("PASS: JSON, StaticArrays, StatsBase, Unitful, DataFrames, and Roots")

# Common numerical utilities: finite differences, quadrature, and containers.
derivative = FiniteDiff.finite_difference_derivative(sin, 1.0)
@assert isapprox(derivative, cos(1.0); atol=1e-7)
integral, error_estimate = QuadGK.quadgk(sin, 0.0, pi)
@assert isapprox(integral, 2.0; atol=1e-10)
@assert error_estimate < 1e-8
stack = DataStructures.Stack{Int}()
push!(stack, 1)
push!(stack, 2)
@assert pop!(stack) == 2 && pop!(stack) == 1
println("PASS: FiniteDiff, QuadGK, and DataStructures")

# CSV/Tables and categorical columns cover the common tabular data path.
csv_data = CSV.read(IOBuffer("city,population\nA,10\nB,20\n"), DataFrame)
@assert nrow(csv_data) == 2
@assert csv_data.population == [10, 20]
@assert Tables.istable(typeof(csv_data))
categories = CategoricalArrays.categorical(["north", "south", "north"])
@assert length(CategoricalArrays.levels(categories)) == 2
@assert count(==("north"), categories) == 2
println("Zlib_jll product path: ", repr(Zlib_jll.libz))
@assert isfile(Zlib_jll.libz)
zlib_handle = Libdl.dlopen(Zlib_jll.libz)
try
	compress_bound = Libdl.dlsym(zlib_handle, :compressBound)
	compress2 = Libdl.dlsym(zlib_handle, :compress2)
	uncompress = Libdl.dlsym(zlib_handle, :uncompress)
	input = Vector{UInt8}(codeunits("CSV uses Termux zlib through Zlib_jll."))
	compressed = Vector{UInt8}(undef, Int(ccall(compress_bound, Culong, (Culong,), Culong(length(input)))))
	compressed_length = Ref{Culong}(Culong(length(compressed)))
	@assert ccall(compress2, Cint,
		(Ptr{UInt8}, Ptr{Culong}, Ptr{UInt8}, Culong, Cint),
		compressed, compressed_length, input, Culong(length(input)), Cint(6)) == 0
	output = Vector{UInt8}(undef, length(input))
	output_length = Ref{Culong}(Culong(length(output)))
	@assert ccall(uncompress, Cint,
		(Ptr{UInt8}, Ptr{Culong}, Ptr{UInt8}, Culong),
		output, output_length, compressed, compressed_length[]) == 0
	@assert output_length[] == length(input) && output == input
finally
	Libdl.dlclose(zlib_handle)
end
io = IOBuffer()
PrettyTables.pretty_table(io, csv_data)
@assert occursin("population", String(take!(io)))
println("PASS: CSV, Tables, CategoricalArrays, PrettyTables, and Termux zlib JLL override")

rng_a = StableRNGs.StableRNG(1234)
rng_b = StableRNGs.StableRNG(1234)
@assert rand(rng_a, UInt64, 16) == rand(rng_b, UInt64, 16)
println("PASS: StableRNGs deterministic random stream")

# Graphs and Distances cover a small, deterministic graph/numerics workload.
graph = Graphs.SimpleGraph(4)
Graphs.add_edge!(graph, 1, 2)
Graphs.add_edge!(graph, 2, 4)
@assert Graphs.nv(graph) == 4 && Graphs.ne(graph) == 2
@assert Graphs.has_path(graph, 1, 4)
@assert Distances.evaluate(Distances.Euclidean(), [0.0, 0.0], [3.0, 4.0]) == 5.0

interpolant = Interpolations.linear_interpolation([0.0, 1.0, 2.0], [0.0, 2.0, 4.0])
@assert interpolant(0.5) ≈ 1.0

benchmark_data = collect(1:16)
benchmark = BenchmarkTools.@benchmarkable sum($benchmark_data) evals=1
trial = BenchmarkTools.run(benchmark; samples=1, evals=1, seconds=0.01)
@assert !isempty(trial.times)
println("PASS: Graphs, Distances, Interpolations, and BenchmarkTools")

# Force the actual BLAS entry point used by LinearAlgebra.
a = Float64[1 2; 3 4]
c = zeros(Float64, 2, 2)
LinearAlgebra.BLAS.gemm!('N', 'N', 1.0, a, a, 0.0, c)
@assert c == Float64[7 10; 15 22]
println("PASS: Termux BLAS matrix multiplication")

# Exercise both FFTW precisions, real transforms, a 2D transform, and plan reuse.
FFTW.set_num_threads(1)
x64 = ComplexF64[complex(i, i % 5) for i in 1:32]
@assert isapprox(ifft(fft(x64)), x64; atol=1e-12, rtol=1e-12)

x32 = ComplexF32[complex(Float32(i), Float32(i % 5)) for i in 1:32]
@assert isapprox(ifft(fft(x32)), x32; atol=1e-5, rtol=1e-5)

real_input = Float64[cos(2 * pi * i / 16) + sin(2 * pi * i / 4) for i in 0:15]
@assert isapprox(irfft(rfft(real_input), length(real_input)), real_input; atol=1e-12)

matrix = reshape(Float64.(1:64), 8, 8)
@assert isapprox(ifft(fft(matrix)), matrix; atol=1e-12)

plan = plan_fft(x64)
@assert isapprox(ifft(plan * x64), x64; atol=1e-12, rtol=1e-12)
println("PASS: FFTW Float64, Float32, real, 2D, and reusable-plan transforms")

# On Bionic, this JLLWrappers fork exports product paths as strings. Open those
# paths explicitly before looking up native allocator symbols.
tbb_paths = [oneTBB_jll.libtbb, oneTBB_jll.libtbbmalloc, oneTBB_jll.libtbbmalloc_proxy]
@assert all(isfile, tbb_paths) "oneTBB JLL product path is missing"
tbb_handles = Libdl.dlopen.(tbb_paths)
@assert all(handle -> handle != C_NULL, tbb_handles)

# Exercise the C allocator API: allocate, touch, verify, and free native memory.
try
	scalable_malloc = Libdl.dlsym(tbb_handles[2], :scalable_malloc)
	scalable_free = Libdl.dlsym(tbb_handles[2], :scalable_free)
	memory = ccall(scalable_malloc, Ptr{UInt8}, (Csize_t,), Csize_t(4096))
	memory == C_NULL && error("oneTBB scalable_malloc returned NULL")
	try
		for i in 1:4096
			unsafe_store!(memory, UInt8(i % 251), i)
		end
		@assert unsafe_load(memory, 1) == UInt8(1)
		@assert unsafe_load(memory, 2048) == UInt8(2048 % 251)
		@assert unsafe_load(memory, 4096) == UInt8(4096 % 251)
	finally
		ccall(scalable_free, Cvoid, (Ptr{UInt8},), memory)
	end
finally
	foreach(Libdl.dlclose, tbb_handles)
end
println("PASS: oneTBB scalable allocator allocate/write/read/free")

println("FACTORY LIBRARIES: PASS")
