"""Helpers for returning module extension metadata for recorded flakes."""

visibility([
    "//extensions",
])

def extension_metadata(mctx, *, facts):
    """Returns metadata for an extension that records flake fetch paths.

    Args:
      mctx: The module context.
      facts: Facts to return for this evaluation, keyed by NAR hash.

    Returns:
      The result of `mctx.extension_metadata`.
    """

    # Bazel 8.5 records facts in `MODULE.bazel.lock`. Earlier versions record
    # fetch paths in the extension-generated repositories by marking the
    # extension as *not* reproducible.
    if getattr(mctx, "facts", None) == None:
        return mctx.extension_metadata(reproducible = False)

    return mctx.extension_metadata(reproducible = True, facts = facts)
