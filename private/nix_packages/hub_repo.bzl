"""Repository rule for the hub repository of a flake."""

visibility(["//extensions"])

def hub_targets_for_package(module, package):
    """Returns the target names the flake's hub repository aliases for a package.

    Args:
      module: Module declaring the package, for error messages.
      package: The package tag.

    Returns:
      Target names to alias in the hub repository.
    """
    if not package.build_file_content:
        if package.targets:
            fail((
                "module '{module}' sets 'targets' of package '{package}' without " +
                "'build_file_content'"
            ).format(
                module = module.name,
                package = package.name,
            ))
        return package.binaries

    if not package.targets and not package.repo_name:
        fail((
            "module '{module}' sets 'build_file_content' of package '{package}' without " +
            "'targets' or 'repo_name'"
        ).format(
            module = module.name,
            package = package.name,
        ))
    return package.targets

def _hub_impl(rctx):
    rctx.file("BUILD.bazel", "", executable = False)
    for package, targets in rctx.attr.targets.items():
        rctx.file(
            "{}/BUILD.bazel".format(package),
            "".join([
                """\
alias(
    name = "{name}",
    actual = "@{repo}//:{name}",
    visibility = ["//visibility:public"],
)
""".format(name = t, repo = rctx.attr.repos[package])
                for t in targets
            ]),
            executable = False,
        )

hub_repo = repository_rule(
    implementation = _hub_impl,
    attrs = {
        "repos": attr.string_dict(
            mandatory = True,
            doc = "Repository of each package",
        ),
        "targets": attr.string_list_dict(
            mandatory = True,
            doc = "Targets of each package to alias",
        ),
    },
    doc = (
        "Aliases the targets of each package of a flake. A package's " +
        "repository is fetched only when one of its targets is used."
    ),
)
