{
  description = "input of the inline_flake tests of skyflake without a flake.lock";

  # `inline_flake.bash` replaces `{INPUT}` with the path of the input
  # repository.
  inputs.inner.url = "git+file://{INPUT}";

  outputs = { self, inner }: { };
}
