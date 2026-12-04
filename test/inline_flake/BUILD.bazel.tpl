genrule(
    name = "data",
    srcs = [
        "@test//a:data",
        "@test//b:data",
    ],
    outs = ["data.txt"],
    cmd = "printf '%s, %s' \"$$(cat $(location @test//a:data))\" \"$$(cat $(location @test//b:data))\" > $@",
)
