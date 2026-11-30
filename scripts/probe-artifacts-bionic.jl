# Exercise the Artifacts fallback with a tiny registry fixture. Run this with the
# Julia package built from this repository; an unpatched Julia must fail case 1.

using Artifacts
using Base.BinaryPlatforms: HostPlatform, Platform, tags

const ARTIFACTS_SOURCE = get(ENV, "JULIA_ARTIFACTS_SOURCE", "")
const ARTIFACTS_API = if isempty(ARTIFACTS_SOURCE)
	Artifacts
else
	# Let the same probe run against the patched Julia source on a glibc developer
	# machine, without rebuilding Julia. CI and the device use the installed module.
	source = read(ARTIFACTS_SOURCE, String)
	source = replace(source, r"\bArtifacts\b" => "ArtifactsPatched")
	include_string(Main, source)
end

const PACKAGE_UUID = Base.UUID("f5851436-0d7a-5f13-b9de-f02708fd171a")
const GLIBC_HASH = "1111111111111111111111111111111111111111"
const MUSL_HASH = "2222222222222222222222222222222222222222"
const BIONIC_HASH = "3333333333333333333333333333333333333333"
const ARTIFACT_NAME = "Widget"

function write_fixture(path::String; include_bionic::Bool=false)
	entries = [
		("glibc", GLIBC_HASH),
		("musl", MUSL_HASH),
	]
	include_bionic && push!(entries, ("bionic", BIONIC_HASH))

	open(path, "w") do io
		for (libc, hash) in entries
			println(io, "[[", ARTIFACT_NAME, "]]")
			println(io, "arch = \"aarch64\"")
			println(io, "os = \"linux\"")
			println(io, "libc = \"", libc, "\"")
			println(io, "cxxstring_abi = \"cxx11\"")
			println(io, "git-tree-sha1 = \"", hash, "\"")
			println(io)
		end
	end
	return path
end

function with_depot(f::Function, depot::String)
	previous = copy(DEPOT_PATH)
	try
		empty!(DEPOT_PATH)
		push!(DEPOT_PATH, depot)
		ARTIFACTS_API.ARTIFACTS_DIR_OVERRIDE[] = nothing
		ARTIFACTS_API.ARTIFACT_OVERRIDES[] = nothing
		ARTIFACTS_API.load_overrides(force=true)
		return f()
	finally
		empty!(DEPOT_PATH)
		append!(DEPOT_PATH, previous)
		ARTIFACTS_API.ARTIFACTS_DIR_OVERRIDE[] = nothing
		ARTIFACTS_API.ARTIFACT_OVERRIDES[] = nothing
	end
end

function write_uuid_override(depot::String, target::String)
	mkpath(joinpath(depot, "artifacts"))
	open(joinpath(depot, "artifacts", "Overrides.toml"), "w") do io
		println(io, "[\"", PACKAGE_UUID, "\"]")
		println(io, ARTIFACT_NAME, " = \"", target, "\"")
	end
end

function check(condition::Bool, message::String)
	condition || error(message)
end

function main()
	work = mktempdir()
	no_override_depot = joinpath(work, "no-override")
	with_override_depot = joinpath(work, "with-override")
	mkpath(no_override_depot)
	mkpath(with_override_depot)
	toml = write_fixture(joinpath(work, "Artifacts.toml"))
	with_bionic_toml = write_fixture(joinpath(work, "Artifacts-bionic.toml"); include_bionic=true)
	bionic = Platform("aarch64", "linux"; libc="bionic", cxxstring_abi="cxx11")
	glibc = Platform("aarch64", "linux"; libc="glibc", cxxstring_abi="cxx11")
	checks = [
		("bionic falls back only with UUID/name override", () -> begin
			write_uuid_override(with_override_depot, joinpath(work, "termux-artifact"))
			with_depot(with_override_depot) do
				dict = ARTIFACTS_API.load_artifacts_toml(toml; pkg_uuid=PACKAGE_UUID)
				meta = ARTIFACTS_API.artifact_meta(ARTIFACT_NAME, dict, toml; platform=bionic)
				check(meta !== nothing, "the overridden glibc entry was not selected")
				check(meta["git-tree-sha1"] == GLIBC_HASH, "fallback selected the wrong hash")
				target = ARTIFACTS_API.query_override(Base.SHA1(GLIBC_HASH))
				check(target == joinpath(work, "termux-artifact"), "UUID/name override was not mapped to the glibc hash")
			end
		end),
		("bionic stays fail-closed without an override", () -> begin
			with_depot(no_override_depot) do
				dict = ARTIFACTS_API.load_artifacts_toml(toml; pkg_uuid=PACKAGE_UUID)
				meta = ARTIFACTS_API.artifact_meta(ARTIFACT_NAME, dict, toml; platform=bionic)
				check(meta === nothing, "an unoverridden glibc artifact was accepted on bionic")
			end
		end),
		("glibc keeps the native selection path", () -> begin
			write_uuid_override(with_override_depot, joinpath(work, "termux-artifact"))
			with_depot(with_override_depot) do
				dict = ARTIFACTS_API.load_artifacts_toml(toml; pkg_uuid=PACKAGE_UUID)
				meta = ARTIFACTS_API.artifact_meta(ARTIFACT_NAME, dict, toml; platform=glibc)
				check(meta !== nothing && meta["git-tree-sha1"] == GLIBC_HASH, "glibc selection changed")
			end
		end),
		("a native bionic entry wins without an override", () -> begin
			with_depot(no_override_depot) do
				dict = ARTIFACTS_API.load_artifacts_toml(with_bionic_toml; pkg_uuid=PACKAGE_UUID)
				meta = ARTIFACTS_API.artifact_meta(ARTIFACT_NAME, dict, with_bionic_toml; platform=bionic)
				check(meta !== nothing && meta["git-tree-sha1"] == BIONIC_HASH, "the native bionic entry was not selected")
			end
		end),
	]
	if isempty(ARTIFACTS_SOURCE)
		pushfirst!(checks, ("the built Julia host platform reports bionic", () -> begin
			check(get(tags(HostPlatform()), "libc", nothing) == "bionic", "HostPlatform() is not bionic")
		end))
	end

	failures = 0
	for (name, run) in checks
		try
			run()
			println("PASS  ", name)
		catch err
			failures += 1
			println(stderr, "FAIL  ", name, ": ", sprint(showerror, err))
		end
	end
	println("Artifacts bionic probe: ", length(checks) - failures, "/", length(checks))
	return failures == 0 ? 0 : 1
end

exit(main())
