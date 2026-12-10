"""Shared helpers for generating and evaluating inline flakes."""

load(":flake_manifest.bzl", "flake_hash", "manifest_with_known_hash")
load(":nix_command.bzl", "METADATA_TIMEOUT_SECONDS", "last_line", "nix")

visibility([
    "//private/bazel_wrapper",
    "//private/nix_packages",
])

def package_entry(entry, *, flake, inputs):
    """Parses a package entry, `<input>#<attribute path>` or a bare name.

    A bare name is an attribute path of the `nixpkgs` input:

    ```starlark
    package_entry("hello", ...) == struct(
        entry = "hello",
        input = "nixpkgs",
        path = ["hello"],
    )
    package_entry("mytools#python3Packages.black", ...) == struct(
        entry = "mytools#python3Packages.black",
        input = "mytools",
        path = ["python3Packages", "black"],
    )
    ```

    Args:
      entry: The package entry.
      flake: Name of the inline flake, for error messages.
      inputs: Map of input names to flake references.

    Returns:
      The entry, the input that provides the package, and the attribute path
      of the package in that input.
    """
    input, sep, attribute = entry.partition("#")
    if not sep:
        if "nixpkgs" not in inputs:
            fail((
                "inline flake '{flake}' has package entry '{package}' without an " +
                "input prefix and no 'nixpkgs' input. Add a 'nixpkgs' input, " +
                "or write the entry as '<input>#<attribute>', where " +
                "'<input>' is declared in 'inputs'."
            ).format(flake = flake, package = entry))
        input, attribute = "nixpkgs", entry
    elif input not in inputs:
        fail((
            "inline flake '{flake}' has package entry '{package}' with " +
            "undeclared input '{input}'. Add it to 'inputs' or use a " +
            "declared input. Declared inputs: {inputs}."
        ).format(
            flake = flake,
            package = entry,
            input = input,
            inputs = ", ".join(["'{}'".format(name) for name in sorted(inputs)]) or "none",
        ))

    path = attribute.split(".")
    for name in path:
        if not name or " " in name:
            fail((
                "inline flake '{flake}' has package '{package}' with an invalid " +
                "attribute path"
            ).format(flake = flake, package = entry))
    return struct(
        entry = entry,
        input = input,
        path = path,
    )

def inline_flake_files(mctx, *, inputs, outputs_nix, outputs_args):
    """Returns the file contents of a generated inline flake.

    The generated `flake.nix` declares the inputs and calls `outputs.nix`.
    `outputs.nix` is a function that maps the inputs and the arguments in
    `args.json` to the flake outputs, e.g. a package for each entry and
    system. Each extension supplies its own `outputs.nix`, so `nix_packages`
    and `bazel_wrapper` share this generator. `outputs.nix` can use `lookup.nix`
    to find a package entry in an input.

    Args:
      mctx: The module context.
      inputs: Map of input names to flake references.
      outputs_nix: Label of the extension's `outputs.nix`.
      outputs_args: Arguments of `outputs.nix` other than `inputs`, e.g. the
        package entries and systems.

    Returns:
      Map of file names to file contents for `flake.nix`, `outputs.nix`,
      `args.json` and `lookup.nix`.
    """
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
                    "input '{input}' of inline flake '{flake}' has no " +
                    "flake.lock that locks all of its inputs: use a flake " +
                    "tag instead\n{error}"
                ).format(
                    input = name,
                    flake = flake,
                    error = last_line(result.stderr),
                ))
            fail("failed to fetch input '{input}' of inline flake '{flake}':\n{stderr}".format(
                input = name,
                flake = flake,
                stderr = result.stderr,
            ))

        if "rev" not in json.decode(result.stdout)["original"]:
            fail((
                "input '{input}' of inline flake '{flake}' doesn't pin a " +
                "commit, e.g. 'github:NixOS/nixpkgs/<commit>': '{url}'"
            ).format(input = name, flake = flake, url = url))

def inline_flake_manifest(mctx, *, flake, inputs, files, facts):
    """Writes an inline flake and returns its output manifest.

    Args:
      mctx: The module context.
      flake: Name of the inline flake, for its directory and error messages.
      inputs: Map of input names to flake references.
      files: File contents of the generated inline flake.
      facts: Manifests from earlier evaluations, keyed by the flake's NAR
        hash, so an unchanged flake skips evaluation.

    Returns:
      The flake's NAR hash and the store paths of its packages for each
      system.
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
