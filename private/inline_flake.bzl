"""Generates and evaluates the flakes of `inline_flake` tags."""

load(":fetch_paths.bzl", "eval_flake_dir")
load(":flake.bzl", "make_flake")
load(":flake_tag_attrs.bzl", "NIX_PACKAGES_FLAKE_ATTRS")
load(":nix.bzl", "METADATA_TIMEOUT_SECONDS", "last_line", "nix")
load(":package_tag.bzl", "make_package_tag")

visibility("//...")

DEFAULT_SYSTEMS = [
    "x86_64-linux",
    "aarch64-linux",
    "aarch64-darwin",
]

# Attributes of every `inline_flake` tag
INLINE_FLAKE_ATTRS = {
    "inputs": attr.string_dict(
        mandatory = True,
        doc = "Flake reference of each input, by name. Each reference is " +
              "`inputs.<name>.url` in the generated `flake.nix` and must " +
              "pin a commit, e.g. `github:NixOS/nixpkgs/<commit>`.",
    ),
    "systems": attr.string_list(
        default = DEFAULT_SYSTEMS,
        doc = "Systems to evaluate the packages for",
    ),
}

inline_flake_tag = tag_class(
    attrs = NIX_PACKAGES_FLAKE_ATTRS | INLINE_FLAKE_ATTRS | {
        "packages": attr.string_list_dict(
            doc = "Executables in `bin/` of each package, by package entry. " +
                  "Each executable is a `native_binary` target of the " +
                  "package in the hub repository.",
        ),
    },
    doc = "Declares a flake of packages from flake inputs",
)

def package_entry(entry, *, flake, inputs):
    """Parses a package entry, `<input>#<attribute path>` or a bare name.

    Args:
      entry: The package entry, e.g. `nixpkgs#hello` or `hello`.
      flake: Name of the inline flake, for errors.
      inputs: The inputs of the tag.

    Returns:
      `struct(entry, input, path)`. For example:

          package_entry("mytools#python3Packages.black", ...) == struct(
              entry = "mytools#python3Packages.black",
              input = "mytools",
              path = ["python3Packages", "black"],
          )
          package_entry("hello", ...) == struct(
              entry = "hello",
              input = "nixpkgs",
              path = ["hello"],
          )
    """
    input, sep, attribute = entry.partition("#")
    if not sep:
        if "nixpkgs" not in inputs:
            fail((
                "inline flake {flake} has package {package} without an " +
                "input, and no nixpkgs input: write `<input>#{package}`"
            ).format(flake = flake, package = entry))
        input, attribute = "nixpkgs", entry
    elif input not in inputs:
        fail((
            "inline flake {flake} has package {package} of missing input " +
            "{input}.\nvalid inputs are: {inputs}"
        ).format(
            flake = flake,
            package = entry,
            input = input,
            inputs = ", ".join(sorted(inputs)),
        ))

    path = attribute.split(".")
    for name in path:
        if not name or " " in name:
            fail((
                "inline flake {flake} has package {package} with an invalid " +
                "attribute path"
            ).format(flake = flake, package = entry))
    return struct(entry = entry, input = input, path = path)

def _packages_of(module, tags):
    """Returns the packages declared for the `inline_flake` tags in a module.

    Args:
      module: The module.
      tags: `{inline_flake.name: inline_flake}`

    Returns:
      `{inline_flake.name: {package-name: package_entry}}`. For the tags

          inline_flake(
              name = "nixpkgs",
              packages = {"python3Packages.black": ["black"]},
              ...
          )
          package(
              name = "black_mytools",
              flake = "nixpkgs",
              package = "mytools#black",
          )

      it returns

          {
              "nixpkgs": {
                  "black": package_entry("python3Packages.black"),
                  "black_mytools": package_entry("mytools#black"),
              },
          }
    """
    packages = {name: {} for name in tags}
    for name, tag in tags.items():
        for entry in sorted(tag.packages):
            parsed = package_entry(entry, flake = name, inputs = tag.inputs)
            package = parsed.path[-1]
            if package in packages[name]:
                fail((
                    "inline flake {flake} has packages {first} and {second}, " +
                    "both named {package}: declare one with a package tag of " +
                    "another name"
                ).format(
                    flake = name,
                    first = packages[name][package].entry,
                    second = entry,
                    package = package,
                ))
            packages[name][package] = parsed

    for package in module.tags.package:
        if package.flake not in tags:
            continue
        if package.name in packages[package.flake]:
            fail("flake {flake} declares package {package} more than once".format(
                flake = package.flake,
                package = package.name,
            ))
        packages[package.flake][package.name] = package_entry(
            package.package or package.name,
            flake = package.flake,
            inputs = tags[package.flake].inputs,
        )
    return packages

_LOOKUP_NIX = Label("//private:inline_flake_lookup.nix")

def flake_files(mctx, *, inputs, outputs_nix, outputs_args):
    """Returns the file contents of a generated inline flake.

    Args:
      mctx: The module context.
      inputs: `{input-name: flake-url}`
      outputs_nix: Label of `outputs.nix`, a function
        `{ inputs, ... }: <flake outputs>`.
      outputs_args: Attributes passed to `outputs.nix` with `inputs`, e.g.
        `{"packages": {package-name: package_entry}, "systems": [system]}`.

    Returns:
      `{file-name: content}`, e.g. `{"flake.nix": "{ inputs = ...", ...}`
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
        "lookup.nix": mctx.read(_LOOKUP_NIX),
        "outputs.nix": mctx.read(outputs_nix),
    }

def _check_inputs(mctx, *, flake, inputs):
    """Fails unless each input of an inline flake is fully pinned.

    An input is fully pinned if its flake reference pins a commit, and its
    `flake.lock` locks every input of its own.

    Args:
      mctx: The module context.
      flake: Name of the inline flake, for errors.
      inputs: `{input-name: flake-url}`
    """
    for name, url in sorted(inputs.items()):
        result = nix(
            mctx,
            ["flake", "metadata", "--json", "--no-update-lock-file", url],
            timeout = METADATA_TIMEOUT_SECONDS,
        )
        if result.return_code != 0:
            if "--no-update-lock-file" in result.stderr:
                fail((
                    "input {input} of inline flake {flake} has no flake.lock " +
                    "that locks all of its inputs: use a flake tag " +
                    "instead\n{error}"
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
                "input {input} of inline flake {flake} doesn't pin a " +
                "commit, e.g. github:NixOS/nixpkgs/<commit>: {url}"
            ).format(input = name, flake = flake, url = url))

def inline_flake_fetch_paths(mctx, *, flake, inputs, files, facts):
    """Writes an inline flake and returns its fetch paths.

    Args:
      mctx: The module context.
      flake: Name of the inline flake, unique in the extension.
      inputs: `{input-name: flake-url}`
      files: `{file-name: content}` from `flake_files`, written to the
        flake directory.
      facts: Facts recorded by the previous evaluation of the extension.

    Returns:
      `(nar-hash(flake), fetch-paths(flake))`
    """
    for name, content in files.items():
        mctx.file(
            "inline_flake/{}/{}".format(flake, name),
            content,
            executable = False,
        )

    # a `path:` flake can't use a path with a symlink in it
    dir = mctx.path("inline_flake/{}/flake.nix".format(flake)).realpath.dirname

    hash = eval_flake_dir(mctx, "scan", dir)["hash"]
    if hash in facts:
        return hash, facts[hash]

    # The generated flake has no `flake.lock`. Nix locks the flake here, and
    # again when a package repository builds a package. Both locks resolve to
    # the same inputs only if each input is fully pinned.
    _check_inputs(mctx, flake = flake, inputs = inputs)
    return hash, eval_flake_dir(mctx, "fetchPaths", dir)

_OUTPUTS_NIX = Label("//private:inline_flake_outputs.nix")

def inline_flakes_of(mctx, *, tags, module, facts):
    """Converts the `inline_flake` tags of a module to flakes and packages.

    Args:
      mctx: The module context.
      tags: `{inline_flake.name: inline_flake}`
      module: The module.
      facts: Facts recorded by the previous evaluation of the extension.

    Returns:
      `(flakes, packages)`, in the form the extension uses for `flake` and
      `package` tags:

      - `flakes`: `{inline_flake.name: make_flake(...)}`
      - `packages`: a `make_package_tag` for each key of each `packages`
        attribute
    """
    flakes = {}
    packages = []
    for name, entries in _packages_of(module, tags).items():
        tag = tags[name]
        files = flake_files(
            mctx,
            inputs = tag.inputs,
            outputs_nix = _OUTPUTS_NIX,
            outputs_args = {"packages": entries, "systems": tag.systems},
        )
        hash, fetch_paths = inline_flake_fetch_paths(
            mctx,
            flake = name,
            inputs = tag.inputs,
            files = files,
            facts = facts,
        )
        flakes[name] = make_flake(
            tag = tag,
            hash = hash,
            fetch_paths = fetch_paths,
            generated_files = files,
        )
        for entry in sorted(tag.packages):
            packages.append(make_package_tag(
                name = package_entry(entry, flake = name, inputs = tag.inputs).path[-1],
                binaries = tag.packages[entry],
                flake = name,
            ))
    return flakes, packages
