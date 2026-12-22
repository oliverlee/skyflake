"""Exports a store path's uncompressed NAR, .narinfo and runtime closure

The repository reads the path from the local Nix store. If the path is
missing, the rule uses the indexed flake configurations to realise it.
For example, if a program refers to a library at another store path, the
program's NAR contains the program and its reference to the library. The
library's files are in a separate NAR that other programs can also use.

For `/nix/store/<hash>-<name>`, the rule writes `<hash>.narinfo` at the
root of the generated Bazel repository and the NAR at its `URL`,
`nar/<nar-hash>.nar`. The `References` field in the .narinfo file lists
the path's direct references. `runtime_closure.txt` lists the path itself
and all the paths it refers to recursively, sorted one per line. The rule
exports all three files as Bazel targets.

When `nix copy` writes the program to a binary cache, it checks that the
cache already contains the library. With `nix-store --dump`, the rule can
write the program's archive into an empty repository. The .narinfo file
preserves the signatures and content address recorded in the local store.
"""

load("//private/flake:nix_command.bzl", "nix", "nix_build", "require_cache_fetch")
load("//private/flake:nix_store_command.bzl", "nix_store_dump", "nix_store_is_valid", "nix_store_query")
load(":package_build_closure.bzl", "evaluate_packages")

visibility(["//private/remote_cache"])

def store_path_hash(store_path):
    """Extracts the hash used in archive repository names and .narinfo filenames

    Args:
      store_path: A Nix store path of the form `/nix/store/<hash>-<name>`.

    Returns:
      The `<hash>` component of the store path.
    """
    return store_path.rpartition("/")[2].partition("-")[0]

def _try_derivers(rctx, store_path, config, *, no_build, exclude = ()):
    """Runs `nix build` on known derivers until the requested path is valid

    Each deriver is a local .drv file that lists `store_path` as an output.
    Skip the .drv paths in `exclude`. With `no_build`, Nix only substitutes
    the outputs. Return None on success. On failure, return a dict mapping
    each attempted .drv path to its build error.
    """
    failures = {}
    for deriver in nix_store_query(rctx, "--valid-derivers", [store_path]):
        if deriver in exclude:
            continue
        built = nix_build(
            rctx,
            installable = deriver + "^*",
            nix_config = config["nix_config"],
            timeout = config["build_timeout"],
            no_build = no_build,
        )
        if built.return_code == 0 and nix_store_is_valid(rctx, store_path):
            return None
        failures[deriver] = built.stderr or "build did not produce the store path"
    return failures

def _try_realise_with_config(rctx, store_path, config, *, no_build):
    """Restores the path with one flake, returning None or a diagnostic"""
    failures = _try_derivers(rctx, store_path, config, no_build = no_build)
    if failures == None:
        return None

    # Evaluation can restore a source path or register another derivation.
    result = evaluate_packages(
        rctx,
        flake_file = Label(config["flake_file"]),
        hash = config["hash"],
        packages = config["packages"],
    )
    if result.return_code == 0:
        if nix_store_is_valid(rctx, store_path):
            return None
        new_failures = _try_derivers(
            rctx,
            store_path,
            config,
            no_build = no_build,
            exclude = failures,
        )
        if new_failures == None:
            return None
        failures.update(new_failures)

    errors = [deriver + ": " + error for deriver, error in failures.items()]
    if result.return_code != 0:
        errors.append(result.stderr)
    return "\n".join(errors or ["no valid deriver"])

def _realise(rctx, store_path, configs, *, no_build):
    """Tries the indexed flakes in order until the store path is valid"""
    errors = []
    for config in configs:
        error = _try_realise_with_config(rctx, store_path, config, no_build = no_build)
        if error == None:
            return
        errors.append(config["flake_file"] + ": " + error)
    if no_build:
        problem = "unable to find '{}' in a binary cache".format(store_path)
    else:
        problem = "could not realise '{}'".format(store_path)
    fail("{problem}; tried all applicable flakes:\n{errors}".format(
        problem = problem,
        errors = "\n".join(errors),
    ))

def _path_info(rctx, store_path):
    """Returns the local store's metadata for one path"""
    result = nix(rctx, ["path-info", "--json", store_path])
    if result.return_code != 0:
        fail("failed to read metadata for '{path}':\n{stderr}".format(
            path = store_path,
            stderr = result.stderr,
        ))
    metadata = json.decode(result.stdout)

    # Older versions of Nix return a list of records.
    return metadata[0] if type(metadata) == "list" else metadata[store_path]

def _write_nar_and_narinfo(rctx, store_path):
    """Writes the NAR and .narinfo files for a local store path

    Args:
      rctx: The repository context.
      store_path: The Nix store path to archive.

    Returns:
      `[narinfo, nar]`, both paths relative to the generated repository root.
    """

    info = _path_info(rctx, store_path)
    nar_hash = nix_store_query(rctx, "--hash", [store_path])[0]
    nar_size = str(info["narSize"])
    nar = "nar/{hash}.nar".format(hash = nar_hash.partition(":")[2])
    nix_store_dump(rctx, store_path, nar)

    references = sorted([
        path.rpartition("/")[2]
        for path in info["references"]
    ])
    fields = [
        ("StorePath", store_path),
        ("URL", nar),
        ("Compression", "none"),
        # Storing the dump uncompressed lets us reuse the hash and size
        # Nix already recorded for the NAR.
        ("FileHash", nar_hash),
        ("FileSize", nar_size),
        ("NarHash", nar_hash),
        ("NarSize", nar_size),
        ("References", " ".join(references)),
    ]
    if info.get("ca"):
        fields.append(("CA", info["ca"]))
    for signature in sorted(info.get("signatures", [])):
        fields.append(("Sig", signature))

    narinfo = store_path_hash(store_path) + ".narinfo"
    rctx.file(
        narinfo,
        "".join(["{name}: {value}\n".format(name = name, value = value) for name, value in fields]),
        executable = False,
    )
    return [narinfo, nar]

def _impl(rctx):
    store_path = rctx.attr.store_path
    if not nix_store_is_valid(rctx, store_path):
        index = json.decode(rctx.read(rctx.attr.index, watch = "no"))
        labels = index["store_paths"].get(store_path)
        if not labels:
            fail("store path '{}' is missing from the NAR index".format(store_path))
        configs = [index["flakes"][label] for label in labels]
        _realise(rctx, store_path, configs, no_build = require_cache_fetch(rctx))

    files = _write_nar_and_narinfo(rctx, store_path)
    closure = nix_store_query(rctx, "--requisites", [store_path])
    closure_file = "runtime_closure.txt"
    rctx.file(closure_file, "\n".join(sorted(closure)) + "\n", executable = False)
    files.append(closure_file)
    rctx.file(
        "BUILD.bazel",
        "exports_files({})\n".format(repr(files)),
        executable = False,
    )
    return rctx.repo_metadata(reproducible = True)

nar_repo = repository_rule(
    implementation = _impl,
    attrs = {
        "index": attr.label(
            mandatory = True,
            doc = "The NAR index used to find a build configuration for a missing path.",
        ),
        "store_path": attr.string(
            mandatory = True,
            doc = "The full path in the local Nix store to archive.",
        ),
    },
    doc = "Exports a store path's NAR, .narinfo and runtime closure, " +
          "realising the path locally if needed.",
)
