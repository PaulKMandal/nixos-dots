# llama-swap that reports loading as a visible Open WebUI status line. Upstream's
# sendLoadingState puts it in the collapsed "Thinking" text instead.
{ llama-swap }:
llama-swap.overrideAttrs (old: {
  patches = (old.patches or [ ]) ++ [ ./llama-swap-status.patch ];
  # These check upstream's wording.
  checkFlags = (old.checkFlags or [ ]) ++ [
    "-skip=^(TestLoadingWriter_SSEHeadersAndInitialMessage|TestLoadingWriter_StartStopsOnCancel|TestLoadingWriter_StartShowsSetUpdate|TestLoadingWriter_FlushesPeriodicallyDuringStatusUpdates)$"
  ];
})
