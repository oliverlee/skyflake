"""Exports one Nix store path as an uncompressed NAR and a .narinfo file

The store path must be valid in the local Nix store.
For example, if a program refers to a library at another store path, the
program's NAR contains the program and its reference to the library. The
library's files are in a separate NAR that other programs can also use.

For `/nix/store/<hash>-<name>`, the rule writes `<hash>.narinfo` at the
root of the generated Bazel repository and the NAR at its `URL`,
`nar/<nar-hash>.nar`. It exports both files as Bazel targets.

When `nix copy` writes the program to a binary cache, it checks that the
cache already contains the library. With `nix-store --dump`, the rule can
write the program's archive into an empty repository. The .narinfo file
preserves the signatures and content address recorded in the local store.
"""

load("//private/flake:nix_command.bzl", "nix")
load("//private/flake:nix_store_command.bzl", "nix_store_dump", "nix_store_is_valid", "nix_store_query")

visibility(["//private/remote_cache"])

def store_path_hash(store_path):
    """Extracts the hash used in archive repository names and .narinfo filenames

    Args:
      store_path: A Nix store path of the form `/nix/store/<hash>-<name>`.

    Returns:
      The `<hash>` component of the store path.
    """
    return store_path.rpartition("/")[2].partition("-")[0]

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
        fail("realise '{}' in the local Nix store, then retry the Bazel fetch".format(store_path))

    files = _write_nar_and_narinfo(rctx, store_path)
    rctx.file(
        "BUILD.bazel",
        "exports_files({})\n".format(repr(files)),
        executable = False,
    )
    return rctx.repo_metadata(reproducible = True)

nar_repo = repository_rule(
    implementation = _impl,
    attrs = {
        "store_path": attr.string(
            mandatory = True,
            doc = "The full path in the local Nix store to archive.",
        ),
    },
    doc = "Exports the NAR and .narinfo of a local Nix store path.",
)
