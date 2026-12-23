# Players and episode pages

How the app plays episodes and shows their pages. One set of rules for every place an episode
appears: the #one hub, the episode list, the iPad Mediathek, the blog, the search, the mini
player and Picture in Picture. Decided with Thorsten on 2026-12-09, after YouTube's app.

## One player, one thing playing

- Every episode has one player (`EpisodePlayers.player(for:)`). Its page, the mini player, Picture
  in Picture and the lock screen all show that one player; nothing keeps a second copy.
- One episode plays at a time. Starting another stops the first and forgets it.
- The blog page's own audio and video pause when the app plays, and the app pauses when the page
  plays something the app does not know (`BlogMedia`).

## Opening

| Where | Tap | Result |
|---|---|---|
| Hub, episode list, Mediathek, "Als Nächstes", search hit | cover or row | the episode's page opens and plays |
| Blog article, video (an episode's or any other) | the picture with its round button | the video page opens and plays |
| Blog article, podcast | the card (`BlogPlayerBar`) | plays in the mini player; the article stays |
| Blog discussion card, an episode's video | the picture | the video page opens and plays |
| Blog discussion card, any other video | the picture | plays in the card |
| Mini player | cover or title | the page opens again, playing on |
| Picture in Picture | "back to the app" | the page opens again, playing on |

- **Opening a page plays the episode**, from where the reader left off, once the server has
  confirmed access (`EpisodePlayGate`). Video and podcast alike.
- **A page lies above everything** (`Router.watching`, `VideoPageLayer`): above the tab it was
  opened from, the tab bar and the mini player. It never switches tabs and is never pushed on a
  tab's stack. A keyboard that is up goes as the page opens; a message being written stays a
  draft (hub#171).
- **A blog article's own video** that is no episode opens the same video page and player
  (Thorsten, 2026-12-17, ios#369: "Episodes' player", one code path). `BlogMedia` makes an
  `Episode` of it (`isArticleVideo`) from what the page reports: the file, the WebVTT captions,
  the picture, the title (the figure's caption, else its article's headline, also in the front
  page's list of whole articles). Its page has no number,
  no show notes and no "Als Nächstes"; comments are the article's. It needs no `EpisodePlayGate`,
  and its place is kept on the device only (key `card-article-…`). Subtitles start off, as for
  every episode (`CaptionsSetting`). In the article it shows only its picture and a round play
  button (`BlogPlayerBar`); it never plays there with controls of the page. A video inside an
  embed's frame (YouTube) plays in the frame.
- A search hit's episode is looked up while a loading page lies above the search
  (`Router.videoRequest`, `SearchVideoPage`).

## Leaving a page

- **Leaving is a real back**: what shows is exactly the screen the page was opened from.
- The ways out, all the same (`Router.minimizePage`): the chevron top left, a swipe down (on the
  video, or on the podcast page's top bar), a swipe from the left edge, VoiceOver's escape.
- **Where the episode goes on**:
  - a playing video: the system's Picture in Picture window. Its × ends the video.
  - a podcast, a paused video, or a video while Picture in Picture is switched off in Settings:
    the mini player card above the tab bar. Its × or a swipe down ends it.
- **Anything that opens somewhere else while a page lies on top** (a push, a chat link,
  another tab) minimizes the page first, by the same rule, so what opened shows.
- Leaving the app while a video plays: Picture in Picture, as iOS does on its own.

## The pages

- **Video page** (`EpisodePage`): the video pinned at the top, black behind the status bar; under
  it title, description (five lines, "mehr" opens a sheet), comments, "Als Nächstes". Sheets
  open right under the video, which plays on. Full screen works over an open sheet at once; the
  sheet is there again afterwards (hub#170).
- **Podcast page** (`AudioPageLayer` with `AudioEpisodePage`): cover, notes, transcript; the
  chevron and a top bar to swipe down.
- **Comments**: the article's discussion thread, newest first; members write at the foot.

## The video controls

After YouTube's, with the features the app has (`BrandVideoPlayer`): chevron top left (minimize;
in full screen it closes full screen); autoplay, AirPlay, a small CC switch and the speed menu
top right; restart, play or pause, next in the middle; the time bottom left, full screen bottom
right; the red bar to drag, a thin red line while the controls are away. Gestures: double tap
±10 s (more taps add up), hold for 2×, swipe up for full screen, swipe down to minimize (full
screen: to close it). In an iPad window the chevron stands beside the window's own controls
(`clearOfWindowControls`, hub#172). Autoplay counts down five seconds at the end, then plays "Als Nächstes".
Not while a comment is being written (the field in the comments has the keyboard or holds
something): the video stops at its end, and nothing starts by itself after sending or closing the
comments (hub#187). A text not sent stays with its video's thread (Element X's draft store).
