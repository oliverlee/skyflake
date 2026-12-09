"""Shared helpers for generating and evaluating inline flakes."""

load(":flake_manifest.bzl", "flake_hash", "manifest_with_known_hash")
load(":nix_command.bzl", "METADATA_TIMEOUT_SECONDS", "last_line", "nix")

visibility([
    "//private/bazel_wrapper",
    "//private/nix_packages",
])

def package_entry(entry, *, flake, inputs):
    """Parses a package entry, `<input>#<attribute path>` or a bare name.

    Args:
      entry: Package entry as `<input>#<attribute path>` or `<attribute path>`.
      `<attribute path>` is interpreted with `nixpkgs` as `<input>`.
      flake: inline flake name
      inputs: Dict of inline flake inputs from name to url,
        e.g. { "nixpkgs": "github:nixos/nixpkgs/<commit>" }

    Returns:
      struct with `entry`, `input`, and `path` e.g.
      ```
      struct(
        entry = "nixpkgs#python3Packages.black",
        input = "nixpkgs",
        path = ["python3Packages", "black"],
      )
      ```
    """
    input, sep, attribute = entry.partition("#")
    if not sep:
        if "nixpkgs" not in inputs:
            fail((
                "inline flake {flake} has package entry {package} without an " +
                "input prefix and no `nixpkgs` input. Add a `nixpkgs` input, " +
                "or write the entry as `<input>#<attribute>`, where " +
                "`<input>` is declared in `inputs`."
            ).format(flake = flake, package = entry))
        input, attribute = "nixpkgs", entry
    elif input not in inputs:
        fail((
            "inline flake {flake} has package entry {package} with " +
            "undeclared input `{input}`. Add it to `inputs` or use a " +
            "declared input. Declared inputs: {inputs}."
        ).format(
            flake = flake,
            package = entry,
            input = input,
            inputs = ", ".join(sorted(inputs)) or "none",
        ))

    path = attribute.split(".")
    for name in path:
        if not name or " " in name:
            fail((
                "inline flake {flake} has package {package} with an invalid " +
                "attribute path"
            ).format(flake = flake, package = entry))
    return struct(
        entry = entry,
        input = input,
        path = path,
    )

def inline_flake_files(mctx, *, inputs, outputs_nix, outputs_args):
    """Returns the file contents of a generated inline flake."""
    lines = []
    for name, url in sorted(inputs.items()):
        lines.append("{name}.url = {url};".format(name = json.encode(name), url = json.encode(url)))

    return {
        "args.json": json.encode(outputs_args),
        "flake.nix": """\
{{
  inputs = {{
{inputs}
  }};

  outputs = inputs: import ./outputs.nix ({{ inherit inputs; }} // builtins.fromJSON (builtins.readFile ./args.json));
}}
""".format(inputs = "\n".join(["    {}".format(line) for line in lines])),
        "lookup.nix": mctx.read(Label("//private/flake:inline_flake_lookup.nix")),
        "outputs.nix": mctx.read(outputs_nix),
    }

def _check_inputs(mctx, *, flake, inputs):
    """Fails unless each input of an inline flake is fully pinned."""
    for name, url in sorted(inputs.items()):
        result = nix(
            mctx,
            ["flake", "metadata", "--json", "--no-update-lock-file", url],
            timeout = METADATA_TIMEOUT_SECONDS,
        )
        if result.return_code != 0:
            if "--no-update-lock-file" in result.stderr:
                fail((
                    "input `{input}` of inline flake `{flake}` has no " +
                    "flake.lock that locks all of its inputs: use a flake " +
                    "tag instead\n{error}"
                ).format(
                    input = name,
                    flake = flake,
                    error = last_line(result.stderr),
                ))
            fail("failed to fetch input {input} of inline flake {flake}:\n{stderr}".format(
                input = name,
                flake = flake,
                stderr = result.stderr,
            ))

        if "rev" not in json.decode(result.stdout)["original"]:
            fail((
                "input `{input}` of inline flake `{flake}` doesn't pin a " +
                "commit, e.g. github:NixOS/nixpkgs/<commit>: {url}"
            ).format(input = name, flake = flake, url = url))

def inline_flake_manifest(mctx, *, flake, inputs, files, facts):
    """Writes an inline flake and returns its output manifest.

    The manifest contains the flake's NAR hash and its store paths.
    """
    for name, content in files.items():
        mctx.file(
            "inline_flake/{}/{}".format(flake, name),
            content,
            executable = False,
        )

    flake_file = "inline_flake/{}/flake.nix".format(flake)
    hash = flake_hash(mctx, flake_file)

    # The generated flake has no `flake.lock`. Nix locks the flake here, and
    # again when a package repository builds a package. Both locks resolve to
    # the same inputs only if each input is fully pinned.
    if hash not in facts:
        _check_inputs(mctx, flake = flake, inputs = inputs)
    return manifest_with_known_hash(
        mctx,
        flake_file = flake_file,
        hash = hash,
        facts = facts,
    )
