using DataFrames
using FFTW
using JSON
using Libdl
using LinearAlgebra
using Pkg
using Roots
using StaticArrays
using StatsBase
using Unitful
using oneTBB_jll

const FACTORY_PACKAGES = Pkg.dependencies()

function factory_version(name::String)
	matches = [info for info in values(FACTORY_PACKAGES) if info.name == name]
	length(matches) == 1 || error("expected exactly one $name in the factory manifest")
	version = only(matches).version
	version === nothing && error("no version recorded for $name")
	return version
end

platform = Base.BinaryPlatforms.HostPlatform()
@assert platform.tags["libc"] == "bionic" "expected Termux/Bionic; got $platform"

fftw_version = factory_version("FFTW")
tbb_version = factory_version("oneTBB_jll")
wrappers_version = factory_version("JLLWrappers")
json_version = factory_version("JSON")
staticarrays_version = factory_version("StaticArrays")
statsbase_version = factory_version("StatsBase")
unitful_version = factory_version("Unitful")
dataframes_version = factory_version("DataFrames")
roots_version = factory_version("Roots")
@assert fftw_version == v"1.10.0" "unexpected FFTW version: $fftw_version"
@assert tbb_version == v"2023.1.0+0" "unexpected oneTBB_jll version: $tbb_version"
@assert wrappers_version == v"1.8.2" "unexpected JLLWrappers version: $wrappers_version"
@assert json_version == v"1.13.4" "unexpected JSON version: $json_version"
@assert staticarrays_version == v"1.9.25" "unexpected StaticArrays version: $staticarrays_version"
@assert statsbase_version == v"0.34.14" "unexpected StatsBase version: $statsbase_version"
@assert unitful_version == v"1.29.0" "unexpected Unitful version: $unitful_version"
@assert dataframes_version == v"1.8.3" "unexpected DataFrames version: $dataframes_version"
@assert roots_version == v"3.0.15" "unexpected Roots version: $roots_version"
println("PASS: factory package versions — FFTW $fftw_version, oneTBB_jll $tbb_version")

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
