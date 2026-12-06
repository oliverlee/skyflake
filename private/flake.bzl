"""The record of a flake in the `nix_packages` extension."""

visibility("//...")

def make_flake(*, tag, hash, fetch_paths, generated_files = None):
    """Returns the extension's record of a flake.

    The record isn't a tag: it holds the `flake` or `inline_flake` tag, the
    evaluation of the flake, and the packages of the flake, filled in by the
    package loop.

    Args:
      tag: The `flake` or `inline_flake` tag.
      hash: NAR hash of the flake directory.
      fetch_paths: Fetch paths of the flake.
      generated_files: `{file-name: content}` generated for an
        `inline_flake` tag, or `None` for a `flake` tag.

    Returns:
          struct(
              fetch_paths = fetch_paths,
              generated_files = generated_files,
              hash = hash,
              repos = {package-name: repo},         # starts empty
              tag = tag,
              targets = {package-name: [target]},   # starts empty
          )
    """
    return struct(
        fetch_paths = fetch_paths,
        generated_files = generated_files,
        hash = hash,
        repos = {},
        tag = tag,
        targets = {},
    )
