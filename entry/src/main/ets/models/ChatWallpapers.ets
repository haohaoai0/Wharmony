export enum ChatWallpaperKind {
  Default = 'default',
  None = 'none',
  Gradient = 'gradient'
}

export class ChatWallpaper {
  id: string;
  name: Resource;
  kind: ChatWallpaperKind;
  colors: Array<[ResourceColor, number]>;

  constructor(id: string, name: Resource, kind: ChatWallpaperKind, colors: Array<[ResourceColor, number]> = []) {
    this.id = id;
    this.name = name;
    this.kind = kind;
    this.colors = colors;
  }
}

export const BUILTIN_CHAT_WALLPAPERS: ChatWallpaper[] = [
  new ChatWallpaper('default', $r('app.string.wallpaper_default'), ChatWallpaperKind.Default),
  new ChatWallpaper('none', $r('app.string.wallpaper_none'), ChatWallpaperKind.None),
  new ChatWallpaper('wharmony_fern', $r('app.string.wallpaper_fern'), ChatWallpaperKind.Gradient,
    [[$r('app.color.wallpaper_fern_top'), 0], [$r('app.color.wallpaper_fern_center'), 0.52],
      [$r('app.color.wallpaper_fern_bottom'), 1]]),
  new ChatWallpaper('wharmony_horizon', $r('app.string.wallpaper_horizon'), ChatWallpaperKind.Gradient,
    [[$r('app.color.wallpaper_horizon_top'), 0], [$r('app.color.wallpaper_horizon_center'), 0.56],
      [$r('app.color.wallpaper_horizon_bottom'), 1]]),
  new ChatWallpaper('wharmony_clay', $r('app.string.wallpaper_clay'), ChatWallpaperKind.Gradient,
    [[$r('app.color.wallpaper_clay_top'), 0], [$r('app.color.wallpaper_clay_center'), 0.48],
      [$r('app.color.wallpaper_clay_bottom'), 1]]),
  new ChatWallpaper('wharmony_twilight', $r('app.string.wallpaper_twilight'), ChatWallpaperKind.Gradient,
    [[$r('app.color.wallpaper_twilight_top'), 0], [$r('app.color.wallpaper_twilight_center'), 0.57],
      [$r('app.color.wallpaper_twilight_bottom'), 1]])
];

export function chatWallpaper(id: string): ChatWallpaper {
  return BUILTIN_CHAT_WALLPAPERS.find((row: ChatWallpaper): boolean => row.id === id) ?? BUILTIN_CHAT_WALLPAPERS[0];
}
