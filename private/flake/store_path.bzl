"""Helpers for Nix store paths"""

visibility([
    "//private/nix_packages",
    "//private/remote_cache",
])

def store_path_hash(store_path):
    """Extracts the hash used in archive repository names and .narinfo filenames

    Args:
      store_path: A Nix store path of the form `/nix/store/<hash>-<name>`.

    Returns:
      The `<hash>` component of the store path.
    """
    return store_path.rpartition("/")[2].partition("-")[0]
