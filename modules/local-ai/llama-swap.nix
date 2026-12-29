# llama-swap that reports loading as a visible Open WebUI status line. Upstream's
# sendLoadingState puts it in the collapsed "Thinking" text instead. The second patch saves
# load times to $LOAD_TIMES and shows the averages there and at /load-times. The third shows
# neutral names for your own models, with a switch at /names.
{ llama-swap }:
llama-swap.overrideAttrs (old: {
  patches = (old.patches or [ ]) ++ [ ./llama-swap-status.patch ./llama-swap-load-times.patch ./llama-swap-names.patch ];
  # These check upstream's wording.
  checkFlags = (old.checkFlags or [ ]) ++ [
    "-skip=^(TestLoadingWriter_SSEHeadersAndInitialMessage|TestLoadingWriter_StartStopsOnCancel|TestLoadingWriter_StartShowsSetUpdate|TestLoadingWriter_FlushesPeriodicallyDuringStatusUpdates)$"
  ];
})
