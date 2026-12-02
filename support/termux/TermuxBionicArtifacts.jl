# Helpers included by Pkg.Operations on the Termux/Bionic port. The small
# registry catalog keeps optional native artifacts and Julia cache images out
# of the base package while letting ordinary Pkg.add install both on demand.

function termux_bionic_catalog(pkg_uuid::Base.UUID)
    incomplete = false
    cache_fallback = nothing
    for depot in depots()
        catalog = joinpath(depot, "registries", "TermuxRegistry", "BionicArtifacts.toml")
        isfile(catalog) || continue
        data = TOML.parsefile(catalog)
        package = get(get(data, "packages", Dict{String,Any}()), string(pkg_uuid), nothing)
        cache = get(data, "cache", nothing)
        if cache isa Dict{String,Any} &&
           !isempty(get(cache, "url", "")) &&
           !isempty(get(cache, "sha256", ""))
            if package !== nothing
                return catalog, data, package, cache
            end
            cache_roots = get(cache, "package_uuids", String[])
            cache_roots isa AbstractVector && all(root -> root isa String, cache_roots) ||
                pkgerror("invalid Termux Bionic cache package UUID list")
            if string(pkg_uuid) in cache_roots
                cache_fallback === nothing &&
                    (cache_fallback = (catalog, data, nothing, cache))
            end
        elseif package !== nothing
            incomplete = true
        end
    end
    incomplete && pkgerror("Termux Bionic cache metadata is incomplete for $pkg_uuid")
    return cache_fallback
end

function termux_bionic_verify_sha256(path::String, expected::String, label::String)
    occursin(r"^[0-9a-f]{64}$", expected) || pkgerror("invalid SHA256 for Termux $label")
    actual = open(path, "r") do io
        bytes2hex(SHA.sha256(io))
    end
    actual == expected || pkgerror("Termux $label checksum mismatch: expected $expected, got $actual")
    return nothing
end

function termux_bionic_install_cache!(cache::Dict{String,Any}, depot::String)
    cache_url = get(cache, "url", "")
    cache_sha256 = get(cache, "sha256", "")
    isempty(cache_url) && pkgerror("Termux Bionic cache URL is missing; refusing device-side precompilation")
    isempty(cache_sha256) && pkgerror("Termux Bionic cache SHA256 is missing; refusing device-side precompilation")
    cache_julia = get(cache, "julia_version", "")
    cache_julia == string(VERSION) || pkgerror("Termux cache is for Julia $cache_julia, this runtime is $(VERSION)")
    cache_cpu = get(cache, "cpu_target", "")
    runtime_cpu = get(ENV, "JULIA_CPU_TARGET", "generic")
    cache_cpu == runtime_cpu || pkgerror("Termux cache CPU target is $cache_cpu, runtime target is $runtime_cpu")

    marker = joinpath(depot, "termux", "cache", "$cache_sha256.installed")
    if isfile(marker)
        installed = TOML.parsefile(marker)
        packages = get(installed, "packages", String[])
        compiled_version = "v$(VERSION.major).$(VERSION.minor)"
        if get(installed, "sha256", "") == cache_sha256 &&
           all(package -> isdir(joinpath(depot, "compiled", compiled_version, package)) &&
                          any(file -> endswith(file, ".ji"),
                              readdir(joinpath(depot, "compiled", compiled_version, package))), packages)
            return nothing
        end
        Base.rm(marker; force=true)
    end

    work = mktempdir(depot)
    try
        archive = joinpath(work, "cache.tar.gz")
        unpacked = joinpath(work, "unpacked")
        mkpath(unpacked)
        PlatformEngines.download(cache_url, archive; verbose=true)
        termux_bionic_verify_sha256(archive, cache_sha256, "package cache")
        PlatformEngines.unpack(archive, unpacked; verbose=false)

        manifest_path = joinpath(unpacked, "TermuxCache.toml")
        isfile(manifest_path) || pkgerror("Termux cache has no TermuxCache.toml manifest")
        payload = TOML.parsefile(manifest_path)
        get(payload, "julia_version", "") == string(VERSION) ||
            pkgerror("Termux cache manifest has the wrong Julia version")
        get(payload, "cpu_target", "") == cache_cpu ||
            pkgerror("Termux cache manifest has the wrong CPU target")
        get(payload, "arch", "") == "aarch64" ||
            pkgerror("Termux cache manifest is not for aarch64")
        packages = get(payload, "packages", String[])
        isempty(packages) && pkgerror("Termux cache manifest lists no Julia packages")

        compiled_version = "v$(VERSION.major).$(VERSION.minor)"
        for package in packages
            package isa String && occursin(r"^[A-Za-z0-9_]+$", package) ||
                pkgerror("unsafe package name in Termux cache manifest")
            source = joinpath(unpacked, "compiled", compiled_version, package)
            isdir(source) || pkgerror("Termux cache is missing compiled/$compiled_version/$package")
            target = joinpath(depot, "compiled", compiled_version, package)
            mkpath(target)
            for file in readdir(source)
                cp(joinpath(source, file), joinpath(target, file); force=true)
            end
        end

        mkpath(dirname(marker))
        open(marker, "w") do io
            TOML.print(io, Dict{String,Any}(
                "sha256" => cache_sha256,
                "julia_version" => cache_julia,
                "cpu_target" => cache_cpu,
                "packages" => packages,
            ); sorted=true)
        end
    finally
        Base.rm(work; recursive=true, force=true)
    end
    return nothing
end

function termux_bionic_write_override!(uuid::Base.UUID, name::String, path::String)
    override_file = joinpath(depots1(), "artifacts", "Overrides.toml")
    overrides = isfile(override_file) ? TOML.parsefile(override_file) : Dict{String,Any}()
    package_overrides = get!(overrides, string(uuid)) do
        Dict{String,Any}()
    end
    package_overrides isa Dict || pkgerror("invalid Termux artifact override table for $uuid")

    target = abspath(path)
    if haskey(package_overrides, name)
        existing = package_overrides[name]
        existing == target && return target
        pkgerror("Termux artifact override conflict for $uuid/$name: $existing")
    end
    package_overrides[name] = target

    mkpath(dirname(override_file))
    temporary = tempname(dirname(override_file))
    try
        open(temporary, "w") do io
            TOML.print(io, overrides; sorted=true)
        end
        mv(temporary, override_file; force=true)
    finally
        isfile(temporary) && Base.rm(temporary; force=true)
    end

    # Base.Artifacts memoizes Overrides.toml after its first lookup. Reload it so
    # this Pkg.add and JLLWrappers see the path that was just installed.
    Pkg.Artifacts.ARTIFACT_OVERRIDES[] = nothing
    return target
end

function termux_bionic_install_artifact!(uuid::Base.UUID, pkg_root::String,
                                         package::Dict{String,Any}, platform::AbstractPlatform)
    artifact_name = String(package["artifact"])
    package_artifacts = joinpath(pkg_root, "Artifacts.toml")
    isfile(package_artifacts) || pkgerror("Termux catalog maps $uuid but its Artifacts.toml is missing")
    haskey(TOML.parsefile(package_artifacts), artifact_name) ||
        pkgerror("Termux catalog maps $uuid to missing artifact $artifact_name")

    artifact_sha = String(package["sha256"])
    tree_sha1 = String(package["tree_sha1"])
    artifact_url = String(package["url"])
    occursin(r"^[0-9a-f]{40}$", tree_sha1) || pkgerror("invalid Termux artifact tree hash for $uuid")
    occursin(r"^[0-9a-f]{64}$", artifact_sha) || pkgerror("invalid Termux artifact SHA256 for $uuid")
    startswith(artifact_url, "https://") || pkgerror("Termux artifact URL must use HTTPS")

    depot = depots1()
    metadata_dir = joinpath(depot, "termux", "bionic-artifacts")
    mkpath(metadata_dir)
    metadata_file = joinpath(metadata_dir, "$uuid.toml")
    artifact_meta = Dict{String,Any}(
        "git-tree-sha1" => tree_sha1,
        "download" => [Dict{String,Any}("url" => artifact_url, "sha256" => artifact_sha)],
    )
    open(metadata_file, "w") do io
        TOML.print(io, Dict{String,Any}(artifact_name => artifact_meta); sorted=true)
    end

    artifact_root = ensure_artifact_installed(artifact_name, metadata_file;
                                               platform, verbose=true, quiet_download=false)
    artifact_root isa String || pkgerror("Termux artifact $artifact_name did not install")
    subdir = String(get(package, "subdir", ""))
    install_path = isempty(subdir) ? artifact_root : joinpath(artifact_root, subdir)
    isdir(install_path) || pkgerror("Termux artifact $artifact_name is missing its expected directory $subdir")
    termux_bionic_write_override!(uuid, artifact_name, install_path)
    return nothing
end

function termux_install_bionic_resources(pkg_root::String,
                                         pkg_uuid::Union{Nothing,Base.UUID},
                                         platform::AbstractPlatform)
    get(ENV, "TERMUX_BIONIC_CACHE_BUILD", "") == "1" && return nothing
    pkg_uuid === nothing && return nothing
    get(tags(platform), "libc", nothing) == "bionic" || return nothing

    catalog_info = termux_bionic_catalog(pkg_uuid)
    catalog_info === nothing && return nothing
    _, _, package, cache = catalog_info
    cache isa Dict{String,Any} || pkgerror("Termux Bionic cache metadata is missing")

    # A registry-wide cache is also needed when users first add a pure Julia
    # package (for example Tables). Do not require an FFTW/oneTBB mapping just
    # to fetch its package images.
    termux_bionic_install_cache!(cache, depots1())
    package === nothing && return nothing
    package isa Dict{String,Any} || pkgerror("invalid Termux Bionic catalog entry for $pkg_uuid")

    project_file = joinpath(pkg_root, "Project.toml")
    isfile(project_file) || pkgerror("Termux catalog maps $pkg_uuid but its Project.toml is missing")
    project = TOML.parsefile(project_file)
    get(project, "uuid", "") == string(pkg_uuid) ||
        pkgerror("Termux catalog UUID does not match $(basename(pkg_root))/Project.toml")
    expected_version = String(get(package, "version", ""))
    actual_version = String(get(project, "version", "unknown"))
    actual_version == expected_version ||
        pkgerror("Termux Bionic cache does not support $(get(package, "name", string(pkg_uuid))) $actual_version")

    termux_bionic_install_artifact!(pkg_uuid, pkg_root, package, platform)
    return nothing
end
