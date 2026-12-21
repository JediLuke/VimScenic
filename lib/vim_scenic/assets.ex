defmodule VimScenic.Assets do
  @moduledoc """
  Static assets compiled into the build.

  The editor face is IBM Plex Mono (SIL OFL, see
  assets/fonts/IBM_Plex_Mono/LICENSE.txt).
  """

  use Scenic.Assets.Static,
    otp_app: :vim_scenic,
    alias: [
      mono: "fonts/IBM_Plex_Mono/IBMPlexMono-Regular.ttf",
      mono_bold: "fonts/IBM_Plex_Mono/IBMPlexMono-Bold.ttf",
      mono_italic: "fonts/IBM_Plex_Mono/IBMPlexMono-Italic.ttf",
      mono_bold_italic: "fonts/IBM_Plex_Mono/IBMPlexMono-BoldItalic.ttf"
    ]
end
