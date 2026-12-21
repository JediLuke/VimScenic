# Tests tagged :window open a real window and need a display:
#
#     VIM_SCENIC_DISPLAY=:79 scripts/test --include window
ExUnit.start(exclude: [:window])
