// The window and playback.
using System;
using System.Collections;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Runtime.Versioning;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Data;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Markup;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using WinCore = Windows.Media.Core;
using WinPlay = Windows.Media.Playback;
using WinStore = Windows.Storage;

[assembly: TargetFramework(".NETFramework,Version=v4.8")]
[assembly: AssemblyTitle("Simple Player")]
[assembly: AssemblyProduct("Simple Player")]
[assembly: AssemblyVersion("1.0.0.0")]

namespace SimplePlayer
{
    public static class Program
    {
        [STAThread]
        public static void Main()
        {
            var app = new Application();
            app.DispatcherUnhandledException += (s, e) =>
            {
                MessageBox.Show(e.Exception.Message, "Simple Player", MessageBoxButton.OK, MessageBoxImage.Error);
                e.Handled = true;
            };
            app.Run(new Player().Window);
        }
    }

    public class Player
    {
        static readonly string SettingsFile = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "SimplePlayer", "settings.txt");
        static readonly string PlaylistFolder = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyMusic), "Playlists");

        public readonly Window Window;
        readonly ListBox sidebar; readonly ListView songs; readonly TextBox search;
        readonly TextBlock count, empty, searchHint, nowTitle, nowArtist, elapsed, total, losslessLabel, atmosLabel, qualityLabel;
        readonly Border losslessChip, atmosChip, lyricsPanel;
        readonly Button play, shuffleButton, repeatButton, lyricsButton, soundFor, roomButton, fancyButton, prev, next;
        readonly Grid mainArea, fancyLayer; readonly Border bar; readonly TextBlock fancyTitle, fancyArtist, fancyLyric; readonly Image fancyArt; readonly Button fancyExit;
        readonly RoomView fancyRoom; DateTime songStarted;
        bool fancy; DateTime mouseMoved; Point mouseAt; WindowState stateBefore; ResizeMode resizeBefore; WindowStyle styleBefore;
        readonly Border roomHost; readonly RowDefinition roomRow, lyricsRow;
        readonly Slider seek, volume;
        readonly Image art; readonly StackPanel lyricsLines; readonly ScrollViewer lyricsScroll;
        readonly DockPanel qualityRow;

        readonly WinPlay.MediaPlayer media = new WinPlay.MediaPlayer();
        WinCore.MediaSource source;
        DolbySource dolby;                          // set while a Dolby song is loaded
        bool? dolbyChoice;                          // headphones or speakers picked by hand; null = follow Windows
        int loadId;                                 // goes up with every song, so late callbacks can be ignored

        string folder;
        Dictionary<string, Track> library = new Dictionary<string, Track>(StringComparer.OrdinalIgnoreCase);
        List<Playlist> playlists = new List<Playlist>();
        ListCollectionView view;
        string sortKey; bool sortDown;
        bool scanning, fillingSidebar;

        List<Track> queueSource = new List<Track>();   // the list playback started from
        List<Track> queue = new List<Track>();         // the same, in play order
        Track current;
        bool autoAdvanced; int skipped;                // songs that won't play are skipped when the queue moves on by itself
        bool shuffle, dragging, movingSlider, showLyrics = true, showRoom;
        int repeat;                                    // 0 off, 1 all, 2 one
        List<LyricLine> lyrics; int lyricIndex = -1; DateTime lyricsTouched;
        readonly Random random = new Random();

        T Find<T>(string name) where T : class { return (T)Window.FindName(name); }
        Brush Color(string name) { return (Brush)Window.FindResource(name); }

        public Player()
        {
            using (var s = Assembly.GetExecutingAssembly().GetManifestResourceStream("Window.xaml"))
                Window = (Window)XamlReader.Load(s);

            sidebar = Find<ListBox>("Sidebar"); songs = Find<ListView>("Songs"); search = Find<TextBox>("Search");
            count = Find<TextBlock>("Count"); empty = Find<TextBlock>("Empty"); searchHint = Find<TextBlock>("SearchHint");
            nowTitle = Find<TextBlock>("NowTitle"); nowArtist = Find<TextBlock>("NowArtist");
            elapsed = Find<TextBlock>("Elapsed"); total = Find<TextBlock>("Total");
            losslessLabel = Find<TextBlock>("LosslessLabel"); atmosLabel = Find<TextBlock>("AtmosLabel"); qualityLabel = Find<TextBlock>("QualityLabel");
            losslessChip = Find<Border>("LosslessChip"); atmosChip = Find<Border>("AtmosChip"); lyricsPanel = Find<Border>("LyricsPanel");
            play = Find<Button>("Play"); prev = Find<Button>("Prev"); next = Find<Button>("Next");
            shuffleButton = Find<Button>("Shuffle"); repeatButton = Find<Button>("Repeat"); lyricsButton = Find<Button>("LyricsButton"); soundFor = Find<Button>("SoundFor");
            roomButton = Find<Button>("RoomButton"); roomHost = Find<Border>("RoomHost"); roomRow = Find<RowDefinition>("RoomRow"); lyricsRow = Find<RowDefinition>("LyricsRow");
            roomHost.Child = new RoomView(false) { Now = SoundsNow };
            mainArea = Find<Grid>("MainArea"); fancyLayer = Find<Grid>("FancyLayer"); bar = Find<Border>("Bar"); fancyButton = Find<Button>("FancyButton"); fancyExit = Find<Button>("FancyExit");
            fancyTitle = Find<TextBlock>("FancyTitle"); fancyArtist = Find<TextBlock>("FancyArtist"); fancyLyric = Find<TextBlock>("FancyLyric"); fancyArt = Find<Image>("FancyArt");
            Find<Border>("FancyHost").Child = fancyRoom = new RoomView(true) { Now = SoundsNow, Spectrum = () => dolby == null ? null : dolby.SpectrumAt(media.PlaybackSession.Position) };
            seek = Find<Slider>("Seek"); volume = Find<Slider>("Volume"); art = Find<Image>("Art");
            lyricsLines = Find<StackPanel>("LyricsLines"); lyricsScroll = Find<ScrollViewer>("LyricsScroll"); qualityRow = Find<DockPanel>("QualityRow");

            LoadSettings();
            WireUp();
            ShowModes();
            playlists = Playlist.LoadAll(PlaylistFolder);
            FillSidebar(null);
            Window.Loaded += async (s, e) => await Scan();
        }

        void WireUp()
        {
            Window.SourceInitialized += (s, e) =>
            {
                int on = 1;
                DwmSetWindowAttribute(new WindowInteropHelper(Window).Handle, 20, ref on, 4);   // dark title bar
            };
            Window.Closing += (s, e) => { SaveSettings(); if (dolby != null) dolby.Dispose(); media.Dispose(); };
            Window.PreviewKeyDown += OnKey;

            Find<Button>("NewPlaylist").Click += (s, e) => CreatePlaylist(new List<Track>());
            Find<Button>("Rescan").Click += async (s, e) => await Scan();
            Find<Button>("ChangeFolder").Click += async (s, e) => await ChangeFolder();
            sidebar.SelectionChanged += (s, e) => { if (!fillingSidebar && sidebar.SelectedItem != null) { sortKey = null; ShowList(); } };
            search.TextChanged += (s, e) =>
            {
                searchHint.Visibility = search.Text.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
                if (view != null) { view.Refresh(); UpdateCount(); }
            };

            songs.MouseDoubleClick += (s, e) =>
            {
                var row = ItemsControl.ContainerFromElement(songs, (DependencyObject)e.OriginalSource) as ListViewItem;
                if (row != null && e.ChangedButton == MouseButton.Left) StartFrom((Track)row.Content);
            };
            songs.AddHandler(ButtonBase.ClickEvent, new RoutedEventHandler((s, e) =>
            {
                var header = e.OriginalSource as GridViewColumnHeader;
                if (header != null && header.Column != null) SortBy((string)header.Column.Header);
            }));
            songs.SizeChanged += (s, e) => SizeColumns();
            songs.ContextMenu = new ContextMenu();
            songs.ContextMenuOpening += (s, e) => { if (songs.SelectedItems.Count == 0) e.Handled = true; else BuildSongMenu(songs.ContextMenu); };

            play.Click += (s, e) => TogglePlay();
            next.Click += (s, e) => Step(1, true);
            prev.Click += (s, e) => Previous();
            shuffleButton.Click += (s, e) => { shuffle = !shuffle; BuildQueue(); ShowModes(); };
            repeatButton.Click += (s, e) => { repeat = (repeat + 1) % 3; ShowModes(); };
            lyricsButton.Click += (s, e) => { showLyrics = !showLyrics; ShowSidePanel(); };
            fancyButton.Click += (s, e) => SetFancy(!fancy);
            fancyExit.Click += (s, e) => SetFancy(false);
            Window.PreviewMouseMove += (s, e) =>
            {
                Point p = e.GetPosition(Window);
                if (p == mouseAt) return;                    // Windows also reports moves when the mouse is still
                mouseAt = p; mouseMoved = DateTime.UtcNow;
            };
            roomButton.Click += (s, e) => { showRoom = !showRoom; ShowSidePanel(); };
            soundFor.Click += (s, e) => { dolbyChoice = !ForHeadphones; ShowSoundFor(true); };
            Windows.Media.Devices.MediaDevice.DefaultAudioRenderDeviceChanged += (s, e) =>
                Window.Dispatcher.BeginInvoke(new Action(() => { dolbyChoice = null; ShowSoundFor(true); }));
            lyricsScroll.PreviewMouseWheel += (s, e) => lyricsTouched = DateTime.UtcNow;

            volume.ValueChanged += (s, e) => media.Volume = volume.Value * volume.Value;   // squared sounds even to the ear
            media.Volume = volume.Value * volume.Value;

            seek.AddHandler(Thumb.DragStartedEvent, new DragStartedEventHandler((s, e) => dragging = true));
            seek.AddHandler(Thumb.DragCompletedEvent, new DragCompletedEventHandler((s, e) => { dragging = false; SeekTo(TimeSpan.FromSeconds(seek.Value)); }));
            seek.ValueChanged += (s, e) =>
            {
                if (movingSlider) return;
                if (dragging) elapsed.Text = Track.Format(TimeSpan.FromSeconds(seek.Value));
                else SeekTo(TimeSpan.FromSeconds(seek.Value));
            };

            // Playback events arrive on a background thread.
            media.AudioCategory = WinPlay.MediaPlayerAudioCategory.Media;
            media.MediaEnded += (s, e) => OnUi(OnEnded);
            media.MediaFailed += (s, e) => { string why = e.ErrorMessage; OnUi(() => OnFailed(why)); };
            media.PlaybackSession.PlaybackStateChanged += (s, e) => OnUi(ShowPlayState);

            // Media keys and the Windows volume flyout.
            var keys = media.CommandManager;
            keys.NextBehavior.EnablingRule = WinPlay.MediaCommandEnablingRule.Always;
            keys.PreviousBehavior.EnablingRule = WinPlay.MediaCommandEnablingRule.Always;
            keys.NextReceived += (s, e) => { e.Handled = true; Window.Dispatcher.BeginInvoke(new Action(() => Step(1, true))); };
            keys.PreviousReceived += (s, e) => { e.Handled = true; Window.Dispatcher.BeginInvoke(new Action(Previous)); };

            var timer = new DispatcherTimer(DispatcherPriority.Background) { Interval = TimeSpan.FromMilliseconds(100) };
            timer.Tick += (s, e) => Tick();
            timer.Start();
        }

        // Run on the UI thread, unless another song has been started in the meantime.
        void OnUi(Action action)
        {
            int id = loadId;
            Window.Dispatcher.BeginInvoke(new Action(() => { if (id == loadId) action(); }));
        }

        void OnKey(object sender, KeyEventArgs e)
        {
            bool typing = Keyboard.FocusedElement is TextBox;
            if (e.Key == Key.Escape && fancy) { SetFancy(false); e.Handled = true; }
            else if (e.Key == Key.F11 && (fancy || fancyButton.Visibility == Visibility.Visible)) { SetFancy(!fancy); e.Handled = true; }
            else if (fancy && e.Key != Key.Space) return;
            else if (e.Key == Key.Space && !typing) { TogglePlay(); e.Handled = true; }
            else if (e.Key == Key.F && Keyboard.Modifiers == ModifierKeys.Control) { search.Focus(); search.SelectAll(); e.Handled = true; }
            else if (e.Key == Key.Escape && typing) { search.Clear(); songs.Focus(); e.Handled = true; }
            else if (e.Key == Key.F5) { var ignored = Scan(); e.Handled = true; }
            else if (e.Key == Key.Enter && songs.IsKeyboardFocusWithin && songs.SelectedItem != null && !(Keyboard.FocusedElement is ButtonBase))
            { StartFrom((Track)songs.SelectedItem); e.Handled = true; }
            else if (e.Key == Key.Delete && songs.IsKeyboardFocusWithin && SelectedPlaylist != null) { RemoveSelected(); e.Handled = true; }
        }

        // ---- Library ---------------------------------------------------------

        async Task Scan()
        {
            if (scanning) return;
            scanning = true;
            empty.Text = "Reading your music...";
            count.Text = "Reading...";
            var old = library;
            string root = folder;
            try
            {
                List<Track> found = await Task.Run(() => Library.FindFiles(root).AsParallel().WithDegreeOfParallelism(4).Select(path =>
                {
                    try
                    {
                        Track known;
                        var info = new FileInfo(path);
                        if (old.TryGetValue(path, out known) && known.Modified == info.LastWriteTimeUtc && known.Size == info.Length) return known;
                        return Library.Read(path);
                    }
                    catch (IOException) { return null; }          // vanished or locked while scanning
                    catch (UnauthorizedAccessException) { return null; }
                }).Where(t => t != null).ToList());
                library = found.ToDictionary(t => t.FilePath, StringComparer.OrdinalIgnoreCase);
                if (current != null && library.ContainsKey(current.FilePath)) library[current.FilePath].IsPlaying = true;
            }
            finally { scanning = false; }
            ShowList();
        }

        async Task ChangeFolder()
        {
            if (scanning) return;
            using (var d = new System.Windows.Forms.FolderBrowserDialog())
            {
                d.Description = "Pick the folder your music is in";
                d.ShowNewFolderButton = false;
                d.SelectedPath = folder;
                if (d.ShowDialog() != System.Windows.Forms.DialogResult.OK) return;
                folder = d.SelectedPath;
            }
            SaveSettings();
            await Scan();
        }

        Playlist SelectedPlaylist
        {
            get { var item = sidebar.SelectedItem as ListBoxItem; return item == null ? null : item.Tag as Playlist; }
        }

        void ShowList()
        {
            Playlist p = SelectedPlaylist;
            List<Track> tracks;
            if (p == null)
                tracks = library.Values.OrderBy(t => t.Artist, StringComparer.CurrentCultureIgnoreCase)
                    .ThenBy(t => t.Album, StringComparer.CurrentCultureIgnoreCase).ThenBy(t => t.TrackNo)
                    .ThenBy(t => t.Title, StringComparer.CurrentCultureIgnoreCase).ToList();
            else
                tracks = p.Songs.Where(library.ContainsKey).Select(s => library[s]).ToList();

            view = new ListCollectionView(tracks);
            view.Filter = o =>
            {
                var t = (Track)o;
                return search.Text.Trim().Split(' ').All(w => Has(t.Title, w) || Has(t.Artist, w) || Has(t.Album, w));
            };
            ApplySort();
            songs.ItemsSource = view;
            UpdateCount();
        }

        static bool Has(string text, string word)
        {
            return CultureInfo.CurrentCulture.CompareInfo.IndexOf(text, word, CompareOptions.IgnoreCase | CompareOptions.IgnoreNonSpace) >= 0;
        }

        void UpdateCount()
        {
            int n = view.Count;
            count.Text = n + (n == 1 ? " song" : " songs");
            empty.Text = n > 0 ? "" : scanning ? "Reading your music..." : search.Text.Trim().Length > 0 ? "No songs match your search."
                : SelectedPlaylist != null ? "This playlist is empty.\nRight-click songs in All songs to add them."
                : "No music found in\n" + folder + "\nUse Change music folder to pick another one.";
        }

        void SortBy(string header)
        {
            if (sortKey == header && sortDown) { sortKey = null; sortDown = false; }    // third click: back to normal order
            else { sortDown = sortKey == header; sortKey = header; }
            ApplySort();
        }

        void ApplySort()
        {
            view.CustomSort = sortKey == null ? null : new TrackSort(sortKey, sortDown);
        }

        class TrackSort : IComparer
        {
            readonly string key; readonly int sign;
            public TrackSort(string k, bool down) { key = k; sign = down ? -1 : 1; }
            static int Text(string a, string b) { return string.Compare(a, b, StringComparison.CurrentCultureIgnoreCase); }
            static long Quality(Track t) { return (t.Lossless ? 1L << 40 : 0) + (t.Lossless ? (long)t.SampleRate * t.Bits : t.Kbps); }
            public int Compare(object x, object y)
            {
                Track a = (Track)x, b = (Track)y;
                int c = key == "Title" ? Text(a.Title, b.Title) : key == "Artist" ? Text(a.Artist, b.Artist) : key == "Album" ? Text(a.Album, b.Album)
                      : key == "Time" ? a.Duration.CompareTo(b.Duration) : key == "Atmos" ? Text(b.AtmosText, a.AtmosText) : Quality(b).CompareTo(Quality(a));
                return c != 0 ? c * sign : Text(a.FilePath, b.FilePath);
            }
        }

        void SizeColumns()
        {
            var c = ((GridView)songs.View).Columns;
            double[] rest = { 158, 112, 66, 58 };                 // quality, lossless, atmos, time
            double room = songs.ActualWidth - rest.Sum() - 16;
            if (room < 210) { room += rest[3]; rest[3] = 0; }     // tight: drop the album, then the time, then the artist
            bool showAlbum = room > 380, showArtist = room > 210;
            room = Math.Max(100, room);
            c[0].Width = room * (showAlbum ? 0.40 : showArtist ? 0.58 : 1);
            c[1].Width = room * (showAlbum ? 0.28 : showArtist ? 0.42 : 0);
            c[2].Width = showAlbum ? room * 0.32 : 0;
            for (int i = 0; i < rest.Length; i++) c[i + 3].Width = rest[i];
        }

        // ---- Playlists -------------------------------------------------------

        void FillSidebar(Playlist select)
        {
            fillingSidebar = true;
            sidebar.Items.Clear();
            sidebar.Items.Add(new ListBoxItem { Content = "All songs" });
            foreach (Playlist p in playlists)
            {
                Playlist list = p;
                var menu = new ContextMenu();
                AddItem(menu, "Rename", () => RenamePlaylist(list));
                AddItem(menu, "Delete", () => DeletePlaylist(list));
                sidebar.Items.Add(new ListBoxItem
                {
                    Content = new TextBlock { Text = p.Name, TextTrimming = TextTrimming.CharacterEllipsis },
                    Tag = p, ContextMenu = menu
                });
            }
            sidebar.SelectedItem = sidebar.Items.Cast<ListBoxItem>().FirstOrDefault(i => i.Tag == select) ?? sidebar.Items[0];
            fillingSidebar = false;
        }

        static MenuItem AddItem(ItemsControl menu, string text, Action click)
        {
            var item = new MenuItem { Header = new TextBlock { Text = text } };
            if (click != null) item.Click += (s, e) => { e.Handled = true; click(); };
            menu.Items.Add(item);
            return item;
        }

        void BuildSongMenu(ContextMenu menu)
        {
            menu.Items.Clear();
            List<Track> picked = Picked();
            AddItem(menu, "Play", () => StartFrom(picked[0]));
            MenuItem add = AddItem(menu, "Add to playlist", null);
            foreach (Playlist p in playlists.Where(p => p != SelectedPlaylist)) { Playlist list = p; AddItem(add, p.Name, () => AddTo(list, picked)); }
            AddItem(add, "New playlist...", () => CreatePlaylist(picked));
            if (SelectedPlaylist != null)
            {
                bool canMove = picked.Count == 1 && sortKey == null && search.Text.Trim().Length == 0;
                AddItem(menu, "Move up", () => Move(picked[0], -1)).IsEnabled = canMove;
                AddItem(menu, "Move down", () => Move(picked[0], 1)).IsEnabled = canMove;
                AddItem(menu, "Remove from playlist", RemoveSelected);
            }
            AddItem(menu, "Show in folder", () => System.Diagnostics.Process.Start("explorer.exe", "/select,\"" + picked[0].FilePath + "\""));
        }

        // Selected songs in the order they appear, not the order they were clicked.
        List<Track> Picked()
        {
            var chosen = new HashSet<Track>(songs.SelectedItems.Cast<Track>());
            return view.Cast<Track>().Where(chosen.Contains).ToList();
        }

        void AddTo(Playlist p, List<Track> tracks)
        {
            var have = new HashSet<string>(p.Songs, StringComparer.OrdinalIgnoreCase);
            p.Songs.AddRange(tracks.Select(t => t.FilePath).Where(have.Add));
            p.Save();
        }

        void RemoveSelected()
        {
            var gone = new HashSet<string>(Picked().Select(t => t.FilePath), StringComparer.OrdinalIgnoreCase);
            SelectedPlaylist.Songs.RemoveAll(gone.Contains);
            SelectedPlaylist.Save();
            ShowList();
        }

        void Move(Track t, int by)
        {
            // Swap with the neighbour on screen; the file may also hold songs that are missing right now.
            List<Track> shown = view.Cast<Track>().ToList();
            int to = shown.IndexOf(t) + by;
            if (to < 0 || to >= shown.Count) return;
            List<string> list = SelectedPlaylist.Songs;
            int a = list.FindIndex(s => s.Equals(t.FilePath, StringComparison.OrdinalIgnoreCase));
            int b = list.FindIndex(s => s.Equals(shown[to].FilePath, StringComparison.OrdinalIgnoreCase));
            string hold = list[a]; list[a] = list[b]; list[b] = hold;
            SelectedPlaylist.Save();
            ShowList();
            songs.SelectedItem = t;
            songs.ScrollIntoView(t);
        }

        void CreatePlaylist(List<Track> tracks)
        {
            string file = AskPlaylistName("New playlist", "", null);
            if (file == null) return;
            var p = new Playlist { FilePath = file };
            AddTo(p, tracks);
            ReloadPlaylists(tracks.Count > 0 ? SelectedPlaylist : p);
        }

        void RenamePlaylist(Playlist p)
        {
            string file = AskPlaylistName("Rename playlist", p.Name, p);
            if (file == null || file == p.FilePath) return;
            File.Move(p.FilePath, file);
            bool wasOpen = SelectedPlaylist == p;
            p.FilePath = file;
            ReloadPlaylists(wasOpen ? p : SelectedPlaylist);
        }

        void DeletePlaylist(Playlist p)
        {
            if (MessageBox.Show(Window, "Delete the playlist \"" + p.Name + "\"?\nYour songs stay where they are.", "Simple Player",
                MessageBoxButton.OKCancel, MessageBoxImage.Question) != MessageBoxResult.OK) return;
            Microsoft.VisualBasic.FileIO.FileSystem.DeleteFile(p.FilePath, Microsoft.VisualBasic.FileIO.UIOption.OnlyErrorDialogs,
                Microsoft.VisualBasic.FileIO.RecycleOption.SendToRecycleBin);
            ReloadPlaylists(SelectedPlaylist == p ? null : SelectedPlaylist);
        }

        void ReloadPlaylists(Playlist select)
        {
            string open = select == null ? null : select.FilePath;
            playlists = Playlist.LoadAll(PlaylistFolder);
            FillSidebar(playlists.FirstOrDefault(p => string.Equals(p.FilePath, open, StringComparison.OrdinalIgnoreCase)));
            ShowList();
        }

        // Asks for a name and returns the file to use, or null if cancelled.
        string AskPlaylistName(string title, string start, Playlist renaming)
        {
            var box = new TextBox { Text = start, MinWidth = 280 };
            AutomationProperties.SetName(box, "Playlist name");
            var problem = new TextBlock { Foreground = Color("Accent"), Margin = new Thickness(0, 6, 0, 0), MinHeight = 18 };
            var ok = new Button { Content = "Save", IsDefault = true, MinWidth = 76, Background = Color("Selected") };
            var cancel = new Button { Content = "Cancel", IsCancel = true, MinWidth = 76, Margin = new Thickness(8, 0, 0, 0) };
            var buttons = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0, 8, 0, 0) };
            buttons.Children.Add(ok); buttons.Children.Add(cancel);
            var stack = new StackPanel { Margin = new Thickness(18) };
            stack.Children.Add(box); stack.Children.Add(problem); stack.Children.Add(buttons);
            var dialog = new Window
            {
                Title = title, Content = stack, Owner = Window, SizeToContent = SizeToContent.WidthAndHeight, ResizeMode = ResizeMode.NoResize,
                WindowStartupLocation = WindowStartupLocation.CenterOwner, ShowInTaskbar = false, Background = Color("Bg"), Foreground = Color("Text"),
                FontFamily = Window.FontFamily, FontSize = Window.FontSize, UseLayoutRounding = true
            };
            foreach (Type t in new[] { typeof(Button), typeof(TextBox) }) dialog.Resources[t] = Window.FindResource(t);
            dialog.SourceInitialized += (s, e) => { int on = 1; DwmSetWindowAttribute(new WindowInteropHelper(dialog).Handle, 20, ref on, 4); };
            string file = null;
            ok.Click += (s, e) =>
            {
                string name = box.Text.Trim().TrimEnd('.');
                if (name.Length == 0) { problem.Text = "Type a name first."; return; }
                if (name.IndexOfAny(Path.GetInvalidFileNameChars()) >= 0) { problem.Text = "A name can't use \\ / : * ? \" < > |"; return; }
                file = Path.Combine(PlaylistFolder, name + ".m3u8");
                bool same = renaming != null && string.Equals(file, renaming.FilePath, StringComparison.OrdinalIgnoreCase);
                if (File.Exists(file) && !same) { file = null; problem.Text = "You already have a playlist with that name."; return; }
                dialog.DialogResult = true;
            };
            box.SelectAll();
            box.Focus();
            return dialog.ShowDialog() == true ? file : null;
        }

        // ---- Playback --------------------------------------------------------

        void StartFrom(Track t)
        {
            queueSource = view.Cast<Track>().ToList();
            current = t;
            autoAdvanced = false;
            BuildQueue();
            Load(t);
        }

        void BuildQueue()
        {
            queue = queueSource.ToList();
            if (!shuffle) return;
            for (int i = queue.Count - 1; i > 0; i--)
            {
                int j = random.Next(i + 1);
                Track hold = queue[i]; queue[i] = queue[j]; queue[j] = hold;
            }
            if (current != null && queue.Remove(current)) queue.Insert(0, current);
        }

        void Step(int by, bool byHand)
        {
            if (current == null || queue.Count == 0) return;
            int i = queue.IndexOf(current) + by;
            if (i >= queue.Count || i < 0)
            {
                if (repeat == 0 && !byHand) { media.Pause(); SeekTo(TimeSpan.Zero); return; }
                i = i < 0 ? queue.Count - 1 : 0;
            }
            autoAdvanced = !byHand;
            Load(queue[i]);
        }

        void Previous()
        {
            if (current == null) return;
            if (media.PlaybackSession.Position.TotalSeconds > 3) SeekTo(TimeSpan.Zero);
            else Step(-1, true);
        }

        void TogglePlay()
        {
            if (current == null)
            {
                Track first = songs.SelectedItem as Track ?? (view == null ? null : view.Cast<Track>().FirstOrDefault());
                if (first != null) StartFrom(first);
            }
            else if (source == null) { autoAdvanced = false; Load(current); }      // the last try failed; try again
            else if (IsPlaying) media.Pause();
            else media.Play();
        }

        bool IsPlaying
        {
            get
            {
                var s = media.PlaybackSession.PlaybackState;
                return s == WinPlay.MediaPlaybackState.Playing || s == WinPlay.MediaPlaybackState.Opening || s == WinPlay.MediaPlaybackState.Buffering;
            }
        }

        async void Load(Track t)
        {
            int id = ++loadId;
            foreach (Track x in library.Values) if (x.IsPlaying) x.IsPlaying = false;
            current = t;
            t.IsPlaying = true;
            media.Source = null;
            songStarted = DateTime.UtcNow;
            ShowNow(t);
            ShowLyrics(Lyrics.ForTrack(t.FilePath));
            try
            {
                if (dolby != null) { dolby.Dispose(); dolby = null; }
                WinStore.StorageFile file = await WinRt.Wait(WinStore.StorageFile.GetFileFromPathAsync(t.FilePath));
                if (id != loadId) return;
                var old = source;
                if (IsDolby(t))
                {
                    bool headphones = ForHeadphones;
                    DolbySource made = await Task.Run(() => new DolbySource(t.FilePath, headphones));
                    if (id != loadId) { made.Dispose(); return; }
                    dolby = made;
                    source = WinCore.MediaSource.CreateFromMediaStreamSource(made.Media);
                }
                else source = WinCore.MediaSource.CreateFromStorageFile(file);
                var item = new WinPlay.MediaPlaybackItem(source);
                var info = item.GetDisplayProperties();
                info.Type = Windows.Media.MediaPlaybackType.Music;
                info.MusicProperties.Title = t.Title;
                info.MusicProperties.Artist = t.Artist;
                info.MusicProperties.AlbumTitle = t.Album;
                item.ApplyDisplayProperties(info);
                media.Source = item;
                if (old != null) old.Dispose();
                media.Play();
                // Reading the cover while the song is still opening would hold the sound up.
                for (int i = 0; i < 60 && id == loadId && media.PlaybackSession.Position <= TimeSpan.Zero; i++) await Task.Delay(50);
                if (id == loadId) await ShowArt(file, item, id);
            }
            catch (Exception ex)
            {
                if (id == loadId) OnFailed(File.Exists(t.FilePath) ? ex.Message : "The file isn't there any more.");
            }
        }

        static bool IsDolby(Track t) { return t.Codec.StartsWith("Dolby Digital", StringComparison.Ordinal); }

        bool ForHeadphones { get { return dolbyChoice ?? DolbySource.OnHeadphones(); } }

        // Dolby sound is placed differently for headphones and speakers.
        void ShowSoundFor(bool apply)
        {
            bool headphones = ForHeadphones;
            soundFor.Visibility = current != null && IsDolby(current) ? Visibility.Visible : Visibility.Collapsed;
            soundFor.Content = headphones ? "For headphones" : "For speakers";
            soundFor.ToolTip = "Dolby sound is set for " + (headphones ? "headphones. Click for speakers." : "speakers. Click for headphones.");
            ShowSidePanel();
            if (!apply || dolby == null || dolby.Headphones == headphones) return;
            dolby.Headphones = headphones;
            SeekTo(media.PlaybackSession.Position);      // decode again from here, the new way
        }

        // ---- 3D room and Fancy Atmos -----------------------------------------

        SoundSpot[] SoundsNow()
        {
            if (dolby == null) return null;
            TimeSpan at = media.PlaybackSession.Position;
            SoundSpot[] all = dolby.SceneAt(at);
            if (all == null || !Singing(at)) return all;
            // Many songs have no separate dot for the singer: the voice is shared between the front dots. The lyrics tell us when.
            foreach (SoundSpot s in all) if (s.Kind == 1 && s.Level > 0.35) return all;
            for (int i = 0; i < all.Length; i++) if ((all[i].Kind == 0 || all[i].Kind == 5) && all[i].Z > 0.6 && all[i].Y < 0.2) all[i].Kind = 1;
            return all;
        }

        // Is a lyric line being sung right now? A line counts for up to 6 seconds, or until the next one.
        bool Singing(TimeSpan at)
        {
            if (lyrics == null || lyrics[0].Time == null) return false;
            int i = lyrics.FindLastIndex(l => l.Time.Value <= at);
            return i >= 0 && lyrics[i].Text.Length > 0 && (at - lyrics[i].Time.Value).TotalSeconds < 6;
        }

        void SetFancy(bool on)
        {
            if (on == fancy) return;
            FillScreen(on);
            ShowFancyLayer(on);
        }

        void FillScreen(bool on)
        {
            if (on)
            {
                stateBefore = Window.WindowState; resizeBefore = Window.ResizeMode; styleBefore = Window.WindowStyle;
                Window.WindowState = WindowState.Normal;     // so it covers the taskbar too when it was already maximized
                Window.WindowStyle = WindowStyle.None;
                Window.ResizeMode = ResizeMode.NoResize;
                Window.WindowState = WindowState.Maximized;
            }
            else
            {
                Window.WindowState = WindowState.Normal;
                Window.WindowStyle = styleBefore;
                Window.ResizeMode = resizeBefore;
                Window.WindowState = stateBefore;
            }
            SetThreadExecutionState(on ? 0x80000002 : 0x80000000);      // keep the screen awake while it's showing
        }

        void ShowFancyLayer(bool on)
        {
            fancy = on;
            mouseMoved = DateTime.UtcNow;
            bar.Opacity = 1; bar.IsHitTestVisible = true; fancyExit.Opacity = 1;
            Window.Cursor = null; Window.ForceCursor = false;
            mainArea.Visibility = on ? Visibility.Hidden : Visibility.Visible;
            fancyLayer.Visibility = on ? Visibility.Visible : Visibility.Collapsed;
            fancyButton.Content = on ? "Exit fancy" : "Fancy Atmos";
            ShowSidePanel();
            ShowFancy();
        }

        // Keeps the full-screen text up to date, and tucks the controls away when the mouse rests.
        void ShowFancy()
        {
            if (!fancy || current == null) return;
            fancyTitle.Text = current.Title;
            fancyArtist.Text = nowArtist.Text;
            // The next cover takes a moment to load; keep the old one up until then instead of flashing an empty frame
            if (fancyRoom.Cover != art.Source && (art.Source != null || (DateTime.UtcNow - songStarted).TotalSeconds > 2))
                fancyRoom.Cover = fancyArt.Source = art.Source;
            bool atmos = IsDolby(current) && current.Atmos == true;
            string line = !atmos ? "This song isn't in Dolby Atmos" : showLyrics && lyricIndex >= 0 && Singing(media.PlaybackSession.Position) ? lyrics[lyricIndex].Text : "";
            if (fancyLyric.Text != line) fancyLyric.Text = line;

            bool awake = bar.IsMouseOver || fancyExit.IsMouseOver || (DateTime.UtcNow - mouseMoved).TotalSeconds < 2.5;
            double fade = bar.Opacity + (awake ? 0.34 : -0.12);
            bar.Opacity = fancyExit.Opacity = Math.Max(0, Math.Min(1, fade));
            bar.IsHitTestVisible = awake;
            Window.ForceCursor = !awake;
            Window.Cursor = awake ? null : Cursors.None;
        }

        async Task ShowArt(WinStore.StorageFile file, WinPlay.MediaPlaybackItem item, int id)
        {
            try
            {
                var thumb = await WinRt.Wait(file.GetThumbnailAsync(WinStore.FileProperties.ThumbnailMode.MusicView, 600));
                if (id != loadId || thumb == null || thumb.Type != WinStore.FileProperties.ThumbnailType.Image) return;
                var forWindows = Windows.Storage.Streams.RandomAccessStreamReference.CreateFromStream(thumb.CloneStream());
                var reader = new Windows.Storage.Streams.DataReader(thumb);
                var bytes = new byte[await WinRt.Wait(reader.LoadAsync((uint)thumb.Size))];
                reader.ReadBytes(bytes);
                if (id != loadId) return;
                var picture = new BitmapImage();
                picture.BeginInit();
                picture.CacheOption = BitmapCacheOption.OnLoad;
                picture.StreamSource = new MemoryStream(bytes);
                picture.EndInit();
                art.Source = picture;
                var info = item.GetDisplayProperties();
                info.Thumbnail = forWindows;
                item.ApplyDisplayProperties(info);
            }
            catch (Exception) { /* no cover: the placeholder stays */ }
        }

        void ShowNow(Track t)
        {
            Window.Title = t.Title + " - " + t.Artist;
            nowTitle.Text = t.Title;
            nowArtist.Text = t.Album.Length > 0 ? t.Artist + "  ·  " + t.Album : t.Artist;
            nowArtist.Foreground = Color("Muted");
            art.Source = null;
            Chip(losslessChip, losslessLabel, t.Lossless ? t.LosslessText : t.Unreadable ? "Lossless: unknown" : "Not lossless", t.Lossless);
            Chip(atmosChip, atmosLabel, t.Atmos == null ? "Dolby Atmos: unknown" : t.Atmos.Value ? "Dolby Atmos" : "No Dolby Atmos", t.Atmos == true);
            qualityLabel.Text = t.FullQualityText;
            qualityRow.Visibility = Visibility.Visible;
            seek.IsEnabled = true;
            ShowSoundFor(false);
            SetSlider(TimeSpan.Zero, t.Duration);
        }

        void Chip(Border chip, TextBlock label, string text, bool good)
        {
            label.Text = text;
            label.Foreground = Color(good ? "Accent" : "Muted");
            chip.BorderBrush = Color(good ? "Accent" : "Thumb");
        }

        void OnEnded()
        {
            // Swapping songs quickly can deliver the old song's ending late, when the new one has only just begun.
            if (media.PlaybackSession.Position.TotalSeconds < 0.5 && current.Duration.TotalSeconds > 1) return;
            if (repeat == 2) { SeekTo(TimeSpan.Zero); media.Play(); }
            else Step(1, false);
        }

        void OnFailed(string why)
        {
            media.Source = null;
            if (source != null) { source.Dispose(); source = null; }
            if (dolby != null) { dolby.Dispose(); dolby = null; }
            nowArtist.Foreground = Color("Accent");
            nowArtist.Text = current.Codec == "Dolby AC-4" ? "This song is in Dolby AC-4, which can't be played here yet."
                : "Can't play this file. " + (why ?? "").Trim();
            seek.IsEnabled = false;
            ShowPlayState();
            if (autoAdvanced && ++skipped < queue.Count) Step(1, false);
        }

        void SeekTo(TimeSpan t)
        {
            if (source == null) return;
            media.PlaybackSession.Position = t;
            lyricsTouched = DateTime.MinValue;
        }

        void Tick()
        {
            ShowFancy();
            if (source == null || current == null) return;
            TimeSpan length = media.PlaybackSession.NaturalDuration, at = media.PlaybackSession.Position;
            if (length <= TimeSpan.Zero) length = current.Duration;
            if (!dragging) SetSlider(at, length);
            FollowLyrics(at);
        }

        void SetSlider(TimeSpan at, TimeSpan length)
        {
            movingSlider = true;
            seek.Maximum = Math.Max(1, length.TotalSeconds);
            seek.Value = at.TotalSeconds;
            movingSlider = false;
            elapsed.Text = Track.Format(at);
            total.Text = Track.Format(length);
        }

        void ShowPlayState()
        {
            bool on = source != null && IsPlaying;
            if (source != null && media.PlaybackSession.PlaybackState == WinPlay.MediaPlaybackState.Playing) skipped = 0;
            play.Content = on ? "\uE769" : "\uE768";
            play.ToolTip = on ? "Pause (Space)" : "Play (Space)";
        }

        void ShowModes()
        {
            shuffleButton.Foreground = Color(shuffle ? "Accent" : "Muted");
            shuffleButton.ToolTip = shuffle ? "Shuffle: on" : "Shuffle: off";
            repeatButton.Foreground = Color(repeat > 0 ? "Accent" : "Muted");
            repeatButton.Content = repeat == 2 ? "\uE8ED" : "\uE8EE";
            repeatButton.ToolTip = new[] { "Repeat: off", "Repeat: all", "Repeat: this song" }[repeat];
            AutomationProperties.SetName(shuffleButton, (string)shuffleButton.ToolTip);
            AutomationProperties.SetName(repeatButton, (string)repeatButton.ToolTip);
        }

        // ---- Lyrics ----------------------------------------------------------

        void ShowLyrics(List<LyricLine> lines)
        {
            lyrics = lines;
            lyricIndex = -1;
            lyricsTouched = DateTime.MinValue;
            lyricsLines.Children.Clear();
            lyricsScroll.ScrollToTop();
            foreach (LyricLine l in lines ?? new List<LyricLine>())
            {
                LyricLine line = l;
                var text = new TextBlock
                {
                    Text = l.Text.Length > 0 ? l.Text : "♪", TextWrapping = TextWrapping.Wrap, FontSize = 15,
                    Padding = new Thickness(0, 5, 0, 5), Foreground = Color(l.Time == null ? "Text" : "Muted")
                };
                if (l.Time != null)
                {
                    text.Cursor = Cursors.Hand;
                    text.MouseLeftButtonUp += (s, e) => SeekTo(line.Time.Value);
                }
                lyricsLines.Children.Add(text);
            }
            ShowSidePanel();
        }

        // Lyrics and the 3D room share the column on the right; it goes away when neither is on.
        void ShowSidePanel()
        {
            lyricsButton.Visibility = lyrics != null ? Visibility.Visible : Visibility.Hidden;
            lyricsButton.Foreground = Color(showLyrics ? "Accent" : "Muted");
            bool words = lyrics != null && showLyrics;
            bool canRoom = current != null && IsDolby(current) && current.Atmos == true && ForHeadphones, room = canRoom && showRoom;
            roomButton.Visibility = canRoom && !fancy ? Visibility.Visible : Visibility.Collapsed;
            fancyButton.Visibility = canRoom || fancy ? Visibility.Visible : Visibility.Collapsed;
            if (fancy) qualityRow.Visibility = Visibility.Visible;
            roomButton.Foreground = Color(showRoom ? "Accent" : "Muted");
            roomButton.ToolTip = showRoom ? "Hide the 3D room" : "Show where each sound is around you";
            roomHost.Visibility = room ? Visibility.Visible : Visibility.Collapsed;
            roomRow.Height = !room ? new GridLength(0) : words ? new GridLength(260) : new GridLength(1, GridUnitType.Star);
            lyricsRow.Height = words ? new GridLength(1, GridUnitType.Star) : new GridLength(0);
            lyricsPanel.Visibility = words || room ? Visibility.Visible : Visibility.Collapsed;
        }

        void FollowLyrics(TimeSpan at)
        {
            if (lyrics == null || lyrics[0].Time == null) return;
            int i = lyrics.FindLastIndex(l => l.Time.Value <= at);
            if (i == lyricIndex) return;
            if (lyricIndex >= 0) ((TextBlock)lyricsLines.Children[lyricIndex]).Foreground = Color("Muted");
            lyricIndex = i;
            if (i < 0) return;
            var line = (TextBlock)lyricsLines.Children[i];
            line.Foreground = Color("Accent");
            if (DateTime.UtcNow - lyricsTouched < TimeSpan.FromSeconds(4)) return;       // let them read ahead
            double y = line.TranslatePoint(new Point(0, line.ActualHeight / 2), lyricsLines).Y;
            lyricsScroll.ScrollToVerticalOffset(y + lyricsLines.Margin.Top - lyricsScroll.ViewportHeight / 2);
        }

        // ---- Settings --------------------------------------------------------

        void LoadSettings()
        {
            folder = Environment.GetFolderPath(Environment.SpecialFolder.MyMusic);
            volume.Value = 0.7;
            try
            {
                foreach (string line in File.ReadAllLines(SettingsFile))
                {
                    int i = line.IndexOf('=');
                    if (i < 0) continue;
                    string key = line.Substring(0, i), value = line.Substring(i + 1);
                    double v;
                    if (key == "folder" && Directory.Exists(value)) folder = value;
                    else if (key == "volume" && double.TryParse(value, NumberStyles.Float, CultureInfo.InvariantCulture, out v)) volume.Value = v;
                    else if (key == "shuffle") shuffle = value == "1";
                    else if (key == "repeat" && (value == "1" || value == "2")) repeat = value[0] - '0';
                    else if (key == "lyrics") showLyrics = value == "1";
                    else if (key == "room") showRoom = value == "1";
                }
            }
            catch (IOException) { /* first run */ }
            catch (UnauthorizedAccessException) { }
        }

        void SaveSettings()
        {
            try
            {
                Directory.CreateDirectory(Path.GetDirectoryName(SettingsFile));
                File.WriteAllLines(SettingsFile, new[] {
                    "folder=" + folder, "volume=" + volume.Value.ToString(CultureInfo.InvariantCulture),
                    "shuffle=" + (shuffle ? 1 : 0), "repeat=" + repeat, "lyrics=" + (showLyrics ? 1 : 0), "room=" + (showRoom ? 1 : 0) });
            }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }

        [DllImport("kernel32.dll")]
        static extern uint SetThreadExecutionState(uint flags);

        [DllImport("dwmapi.dll")]
        static extern int DwmSetWindowAttribute(IntPtr window, int attribute, ref int value, int size);
    }
}
