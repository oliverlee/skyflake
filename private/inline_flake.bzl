"""Generates and evaluates the flake of an `inline_flake` tag."""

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

inline_flake_tag = tag_class(
    attrs = NIX_PACKAGES_FLAKE_ATTRS | {
        "inputs": attr.string_dict(
            mandatory = True,
            doc = "Flake reference of each input, by name. Each reference " +
                  "is `inputs.<name>.url` in the generated `flake.nix` and " +
                  "must pin a commit, e.g. `github:NixOS/nixpkgs/<commit>`.",
        ),
        "packages": attr.string_list_dict(
            doc = "Executables in `bin/` of each package, by package entry. " +
                  "Each executable is a `native_binary` target of the " +
                  "package in the hub repository.",
        ),
        "systems": attr.string_list(
            default = DEFAULT_SYSTEMS,
            doc = "Systems to evaluate the packages for",
        ),
    },
    doc = "Declares a flake of packages from flake inputs",
)

def _package_entry(entry, *, flake, inputs):
    """Parses a package entry, `<input>#<attribute path>` or a bare name.

    Args:
      entry: The package entry, e.g. `nixpkgs#hello` or `hello`.
      flake: Name of the `inline_flake` tag, for errors.
      inputs: The inputs of the tag.

    Returns:
      `struct(entry, input, path)`. For example:

          _package_entry("mytools#python3Packages.black", ...) == struct(
              entry = "mytools#python3Packages.black",
              input = "mytools",
              path = ["python3Packages", "black"],
          )
          _package_entry("hello", ...) == struct(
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
      `{inline_flake.name: {package-name: _package_entry}}`. For the tags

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
                  "black": _package_entry("python3Packages.black"),
                  "black_mytools": _package_entry("mytools#black"),
              },
          }
    """
    packages = {name: {} for name in tags}
    for name, tag in tags.items():
        for entry in sorted(tag.packages):
            parsed = _package_entry(entry, flake = name, inputs = tag.inputs)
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
        packages[package.flake][package.name] = _package_entry(
            package.package or package.name,
            flake = package.flake,
            inputs = tags[package.flake].inputs,
        )
    return packages

_OUTPUTS_NIX = Label("//private:inline_flake_outputs.nix")

def _flake_files(mctx, *, tag, packages):
    """Returns the generated flake files for an `inline_flake` tag.

    Args:
      mctx: The module context.
      tag: The `inline_flake` tag.
      packages: `{package-name: _package_entry}`

    Returns:
      `{file-name: content}`, e.g. `{"flake.nix": "{ inputs = ...", ...}`
    """
    inputs = []
    for name, url in sorted(tag.inputs.items()):
        inputs.append("{name}.url = {url};".format(name = json.encode(name), url = json.encode(url)))

    return {
        "flake.nix": """\
{{
  inputs = {{
{inputs}
  }};

  outputs = inputs: import ./outputs.nix inputs (builtins.fromJSON (builtins.readFile ./packages.json));
}}
""".format(inputs = "\n".join(["    {}".format(input) for input in inputs])),
        "outputs.nix": mctx.read(_OUTPUTS_NIX),
        "packages.json": json.encode({
            "packages": {
                name: {
                    "input": packages[name].input,
                    "path": packages[name].path,
                }
                for name in sorted(packages)
            },
            "systems": tag.systems,
        }),
    }

def _check_inputs(mctx, tag):
    """Fails unless each input of an `inline_flake` tag is fully pinned.

    An input is fully pinned if its flake reference pins a commit, and its
    `flake.lock` locks every input of its own.

    Args:
      mctx: The module context.
      tag: The `inline_flake` tag.
    """
    for name, url in sorted(tag.inputs.items()):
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
                    flake = tag.name,
                    error = last_line(result.stderr),
                ))
            fail("failed to fetch input {input} of inline flake {flake}:\n{stderr}".format(
                input = name,
                flake = tag.name,
                stderr = result.stderr,
            ))

        if "rev" not in json.decode(result.stdout)["original"]:
            fail((
                "input {input} of inline flake {flake} doesn't pin a " +
                "commit, e.g. github:NixOS/nixpkgs/<commit>: {url}"
            ).format(input = name, flake = tag.name, url = url))

def _fetch_paths_of(mctx, *, tag, files, facts):
    """Returns the fetch paths for an `inline_flake` tag.

    Args:
      mctx: The module context.
      tag: The `inline_flake` tag.
      files: The files of the flake, from `_flake_files`.
      facts: Facts recorded by the previous evaluation of the extension.

    Returns:
      `(nar-hash(flake), fetch-paths(flake))`
    """
    for name, content in files.items():
        mctx.file(
            "inline_flake/{}/{}".format(tag.name, name),
            content,
            executable = False,
        )

    # a `path:` flake can't use a path with a symlink in it
    dir = mctx.path("inline_flake/{}/flake.nix".format(tag.name)).realpath.dirname

    hash = eval_flake_dir(mctx, "scan", dir)["hash"]
    if hash in facts:
        return hash, facts[hash]

    # The generated flake has no `flake.lock`. Nix locks the flake here, and
    # again when a package repository builds a package. Both locks resolve to
    # the same inputs only if each input is fully pinned.
    _check_inputs(mctx, tag)
    return hash, eval_flake_dir(mctx, "fetchPaths", dir)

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
        files = _flake_files(mctx, tag = tag, packages = entries)
        hash, fetch_paths = _fetch_paths_of(
            mctx,
            tag = tag,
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
                name = _package_entry(entry, flake = name, inputs = tag.inputs).path[-1],
                binaries = tag.packages[entry],
                flake = name,
            ))
    return flakes, packages
