using Libdl

struct F32Pair
	left::Float32
	right::Float32
end

julia_f32_callback(value::Cfloat)::Cfloat = value * 2.0f0
julia_f64_callback(value::Cdouble)::Cdouble = value * 2.0
const callback_f32 = @cfunction(julia_f32_callback, Cfloat, (Cfloat,))
const callback_f64 = @cfunction(julia_f64_callback, Cdouble, (Cdouble,))

library = Libdl.dlopen(ARGS[1])
symbol(name) = Libdl.dlsym(library, name)

@assert ccall(symbol(:softfp_add_f32), Cfloat,
	(Cfloat, Cfloat), 1.25f0, 2.5f0) == 3.75f0
@assert ccall(symbol(:softfp_add_f64), Cdouble,
	(Cdouble, Cdouble), 1.25, 2.5) == 3.75
@assert ccall(symbol(:softfp_adjust_pair), F32Pair,
	(F32Pair,), F32Pair(1.25f0, 2.5f0)) == F32Pair(2.25f0, 4.5f0)
@assert ccall(symbol(:softfp_invoke_f32), Cfloat,
	(Ptr{Cvoid}, Cfloat), callback_f32, 1.25f0) == 3.0f0
@assert ccall(symbol(:softfp_invoke_f64), Cdouble,
	(Ptr{Cvoid}, Cdouble), callback_f64, 1.25) == 2.75

Libdl.dlclose(library)
println("ARMv7 Android softfp ccall: PASS (Float32, Float64, struct, callbacks)")
