# records the `PATH` of an action
genrule(
    name = "path",
    outs = ["path.txt"],
    cmd = "echo \"$$PATH\" > $@",
)
