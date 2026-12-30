// The 3D room: shows where each Atmos sound is around your head, live. In fancy mode it fills the screen.
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Windows;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Media3D;

namespace SimplePlayer
{
    // One sound: x left to right, y ear level (0) to ceiling (1), z behind to front, all -1 to 1. Level 0 to 1.
    // Kind is the decoder's guess: 0 music, 1 voice, 2 bass, 3 drums, 4 cymbals, 5 ambience.
    public struct SoundSpot { public float X, Y, Z, Level; public int Kind; }

    public class RoomView : FrameworkElement
    {
        public Func<SoundSpot[]> Now;                        // the sounds for this very moment, or null when there's nothing to show
        public Func<float[]> Spectrum;                       // the visualizer bars, low to high (fancy mode)
        public readonly bool Fancy;

        const double Floor = -0.55, Tall = 0.75;             // the floor is below ear level; rooms are lower than they are wide
        const double Away = 5;                               // how far the viewer stands from the middle
        const double StartYaw = -0.42, StartPitch = 0.44;
        double yaw = StartYaw, pitch = StartPitch, sway;     // seen from behind and above, so left is left
        Point grabbed; bool turning;
        double[] shown = new double[0], bars = new double[0], caps = new double[0];     // eased, so nothing flickers
        SoundSpot[] spots = new SoundSpot[0];
        double thump, clock;
        TimeSpan last;
        double scale; Point middle;

        // Back to front: the room, the album cover, far sounds, the head, near sounds
        readonly DrawingVisual back = new DrawingVisual(), far = new DrawingVisual(), front = new DrawingVisual();
        readonly Viewport3DVisual head = new Viewport3DVisual(), stage = new Viewport3DVisual();
        readonly Visual[] layers;
        readonly PerspectiveCamera stageCamera = new PerspectiveCamera { Position = new Point3D(0, 0, Away), LookDirection = new Vector3D(0, 0, -1), UpDirection = new Vector3D(0, 1, 0), NearPlaneDistance = 1, FarPlaneDistance = 20 };
        readonly EmissiveMaterial picture = new EmissiveMaterial();
        const double CoverZ = 1.15, CoverHalf = 0.34, CoverLow = 0.2, CoverHigh = CoverLow + CoverHalf * 2 / Tall;

        // The album cover standing at the front of the room (fancy mode)
        ImageSource cover;
        public ImageSource Cover
        {
            get { return cover; }
            set { cover = value; picture.Brush = value == null ? NoCover : new ImageBrush(value) { Stretch = Stretch.UniformToFill }; }
        }
        readonly PerspectiveCamera camera = new PerspectiveCamera { Position = new Point3D(0, 0, Away), LookDirection = new Vector3D(0, 0, -1), UpDirection = new Vector3D(0, 1, 0), NearPlaneDistance = 1, FarPlaneDistance = 20 };
        readonly MatrixTransform3D turn = new MatrixTransform3D();
        static Model3DGroup model;

        static Brush Solid(byte a, byte r, byte g, byte b) { var x = new SolidColorBrush(Color.FromArgb(a, r, g, b)); x.Freeze(); return x; }
        static Pen Line(Brush b, double w) { var p = new Pen(b, w); p.Freeze(); return p; }
        static Brush Glow(uint c, byte strength)
        {
            byte r = (byte)(c >> 16), g = (byte)(c >> 8), b = (byte)c;
            var x = new RadialGradientBrush(Color.FromArgb(strength, r, g, b), Color.FromArgb(0, r, g, b));
            x.Freeze();
            return x;
        }
        static Brush Flat(uint c) { return Solid(255, (byte)(c >> 16), (byte)(c >> 8), (byte)c); }

        static readonly Brush Ground = Solid(255, 30, 33, 38), Muted = Solid(255, 160, 165, 174), Around = Flat(0xEDB24C), Above = Flat(0x74C0F0),
            AroundGlow = Glow(0xEDB24C, 150), AboveGlow = Glow(0x74C0F0, 150), Shade = Solid(120, 0, 0, 0), Ink = Solid(235, 20, 22, 26), Beat = Glow(0xF47B45, 120), BarBrush = MakeBars(), CapBrush = Solid(200, 255, 205, 175);
        static readonly Pen Grid = Line(Solid(255, 44, 48, 55), 1), Edge = Line(Solid(255, 84, 91, 104), 1), Stem = Line(Solid(110, 160, 165, 174), 1), Ring = Line(Solid(255, 240, 244, 250), 2.5);
        static readonly Typeface Face = new Typeface("Segoe UI");

        // Fancy mode: a colour and an icon for each kind
        static readonly string[] Names = { "Music", "Voice", "Bass", "Drums", "Cymbals", "Ambience" };
        static readonly uint[] Tones = { 0x5FD39B, 0xFFD45E, 0xA98BFF, 0xFF6F6F, 0x5CC8F2, 0xB4BCCB };
        static readonly Brush[] Fill = Array.ConvertAll(Tones, Flat), Halo = Array.ConvertAll(Tones, c => Glow(c, 140));
        static readonly Geometry[] Icons = Array.ConvertAll(new[] {
            "M9,4 L20,2 V15.5 A3.2,2.6 0 1 1 18,13.1 V6.6 L11,7.9 V18.5 A3.2,2.6 0 1 1 9,16.1 Z",
            "M12,1.5 A3.6,3.6 0 0 1 15.6,5.1 V11 A3.6,3.6 0 0 1 8.4,11 V5.1 A3.6,3.6 0 0 1 12,1.5 Z M5.3,10.5 H7.1 A4.9,4.9 0 0 0 16.9,10.5 H18.7 A6.7,6.7 0 0 1 12.9,17.3 V20 H16.2 V22 H7.8 V20 H11.1 V17.3 A6.7,6.7 0 0 1 5.3,10.5 Z",
            "F1 M9,10 C5.5,9 1.8,12 2.2,16.5 C2.6,21 8,23 11.6,20.7 C14,19.2 13.4,17.2 14.4,15.6 C15,14.6 14.8,13.6 14,13 L20.4,5.8 L22.4,6.2 L23.2,3.2 L20.7,1.2 L18.3,3 L18.6,4.2 L12.2,11.2 C11.2,10.5 10,10.3 9,10 Z",
            "M2.5,11 A9.5,3.6 0 0 1 21.5,11 V18 A9.5,3.6 0 0 1 2.5,18 Z M4.6,11 A7.4,2 0 0 0 19.4,11 A7.4,2 0 0 0 4.6,11 Z M3,2.6 L4.2,1.4 L11.6,8.2 L10.6,9.3 Z M21,2.6 L19.8,1.4 L12.4,8.2 L13.4,9.3 Z",
            "M1.5,8 C7,4.2 17,4.2 22.5,8 C17,10.4 7,10.4 1.5,8 Z M11,2.5 H13 V5 H11 Z M11.1,10.6 H12.9 V19 L17,22 H7 L11.1,19 Z",
            "M2,6.6 C5.5,3.4 8.5,3.4 12,6.6 C15.5,9.8 18.5,9.8 22,6.6 V9.2 C18.5,12.4 15.5,12.4 12,9.2 C8.5,6 5.5,6 2,9.2 Z M2,14.6 C5.5,11.4 8.5,11.4 12,14.6 C15.5,17.8 18.5,17.8 22,14.6 V17.2 C18.5,20.4 15.5,20.4 12,17.2 C8.5,14 5.5,14 2,17.2 Z" }, s => { var g = Geometry.Parse(s); g.Freeze(); return g; });

        static readonly Brush NoCover = MakeNoCover();
        static Brush MakeNoCover()
        {
            var g = new DrawingGroup();
            g.Children.Add(new GeometryDrawing(Flat(0x2A2E36), null, new RectangleGeometry(new Rect(-14, -14, 52, 52))));
            g.Children.Add(new GeometryDrawing(Flat(0x6A7180), null, Icons[0]));
            var b = new DrawingBrush(g);
            b.Freeze();
            return b;
        }

        static Brush MakeBars()
        {
            var b = new LinearGradientBrush(Color.FromArgb(230, 255, 180, 130), Color.FromArgb(90, 214, 78, 60), 90);
            b.Freeze();
            return b;
        }

        public RoomView(bool fancy)
        {
            Fancy = fancy;
            ClipToBounds = true;
            Cursor = Cursors.SizeAll;
            if (!fancy) ToolTip = "Drag to turn the room. Double-click to reset.";
            if (model == null) model = HeadModel.Build();
            var scene = new Model3DGroup();
            scene.Children.Add(new AmbientLight(Color.FromRgb(88, 90, 98)));
            scene.Children.Add(new DirectionalLight(Color.FromRgb(225, 220, 212), new Vector3D(0.45, -0.75, -0.6)));
            scene.Children.Add(new DirectionalLight(Color.FromRgb(52, 60, 82), new Vector3D(-0.8, 0.2, -0.3)));
            scene.Children.Add(new Model3DGroup { Children = { model }, Transform = turn });
            head.Children.Add(new ModelVisual3D { Content = scene });
            head.Camera = camera;
            if (fancy)
            {
                Cover = null;
                var things = new Model3DGroup();
                things.Children.Add(new AmbientLight(Color.FromRgb(150, 152, 160)));
                things.Children.Add(new DirectionalLight(Color.FromRgb(90, 88, 84), new Vector3D(0.45, -0.75, -0.6)));
                things.Children.Add(new Model3DGroup { Children = { BuildCover() }, Transform = turn });
                stage.Children.Add(new ModelVisual3D { Content = things });
                stage.Camera = stageCamera;
            }
            layers = new Visual[] { back, stage, far, head, front };
            foreach (Visual v in layers) AddVisualChild(v);
            IsVisibleChanged += (s, e) =>
            {
                CompositionTarget.Rendering -= OnFrame;      // only costs anything while it's on screen
                if (IsVisible) CompositionTarget.Rendering += OnFrame;
            };
            SizeChanged += (s, e) => Draw();
        }

        protected override int VisualChildrenCount { get { return layers == null ? 0 : layers.Length; } }
        protected override Visual GetVisualChild(int i) { return layers[i]; }
        protected override HitTestResult HitTestCore(PointHitTestParameters p) { return new PointHitTestResult(this, p.HitPoint); }

        // A thin slab with the picture on the side that faces into the room
        Model3DGroup BuildCover()
        {
            const double a = CoverHalf, e = 0.014, deep = 0.045;
            double low = CoverLow * Tall, high = CoverHigh * Tall, z = -CoverZ;
            var face = new MeshGeometry3D();
            foreach (var p in new[] { new Point3D(-a, low, z), new Point3D(a, low, z), new Point3D(a, high, z), new Point3D(-a, high, z) }) face.Positions.Add(p);
            foreach (var p in new[] { new Point(0, 1), new Point(1, 1), new Point(1, 0), new Point(0, 0) }) face.TextureCoordinates.Add(p);
            foreach (int i in new[] { 0, 1, 2, 0, 2, 3 }) face.TriangleIndices.Add(i);
            var shine = new MaterialGroup();
            shine.Children.Add(new DiffuseMaterial(Brushes.Black));
            shine.Children.Add(picture);                     // lit from inside, so the colours stay true

            var slab = new MeshGeometry3D();
            double x = a + e, y0 = low - e, y1 = high + e, z0 = z - 0.002, z1 = z - deep;
            var c = new[] { new Point3D(-x, y0, z0), new Point3D(x, y0, z0), new Point3D(x, y1, z0), new Point3D(-x, y1, z0), new Point3D(-x, y0, z1), new Point3D(x, y0, z1), new Point3D(x, y1, z1), new Point3D(-x, y1, z1) };
            foreach (var side in new[] { new[] { 0, 1, 2, 3 }, new[] { 5, 4, 7, 6 }, new[] { 4, 0, 3, 7 }, new[] { 1, 5, 6, 2 }, new[] { 3, 2, 6, 7 }, new[] { 4, 5, 1, 0 } })
            {
                int n = slab.Positions.Count;
                foreach (int i in side) slab.Positions.Add(c[i]);
                foreach (int i in new[] { 0, 1, 2, 0, 2, 3 }) slab.TriangleIndices.Add(n + i);
            }
            var g = new Model3DGroup();
            g.Children.Add(new GeometryModel3D(slab, new DiffuseMaterial(Flat(0xC9CED8))));
            g.Children.Add(new GeometryModel3D(face, shine));
            return g;
        }

        void OnFrame(object sender, EventArgs e)
        {
            TimeSpan t = ((RenderingEventArgs)e).RenderingTime;
            double dt = Math.Min(0.1, (t - last).TotalSeconds);
            if (dt < 0.012) return;                          // plenty at 60 a second, even on faster screens
            last = t;
            Advance(dt);
            Draw();
        }

        static void Ease(ref double v, double target, double dt, double up, double down) { v += (target - v) * (1 - Math.Exp(-dt / (target > v ? up : down))); }

        void Advance(double dt)
        {
            SoundSpot[] now = Now == null ? null : Now();
            if (now != null)
            {
                spots = now;
                if (shown.Length != now.Length) shown = new double[now.Length];
            }
            for (int i = 0; i < shown.Length; i++) Ease(ref shown[i], now == null ? 0 : now[i].Level, dt, 0.02, 0.18);
            if (!Fancy) return;

            clock += dt;
            sway = Math.Sin(clock * 0.22) * 0.12;            // a slow drift, so it feels like a real space
            float[] heard = Spectrum == null ? null : Spectrum();
            if (heard != null && bars.Length != heard.Length) { bars = new double[heard.Length]; caps = new double[heard.Length]; }
            double low = 0;
            for (int i = 0; i < bars.Length; i++)
            {
                // Blended with its neighbours, so it moves like a wave instead of a row of spikes
                double v = heard == null ? 0 : heard[i] * 0.4 + (heard[Math.Max(0, i - 1)] + heard[Math.Min(heard.Length - 1, i + 1)]) * 0.2 + (heard[Math.Max(0, i - 2)] + heard[Math.Min(heard.Length - 1, i + 2)]) * 0.1;
                Ease(ref bars[i], v, dt, 0.02, 0.16);
                caps[i] = Math.Max(bars[i], caps[i] - dt * 0.35);
                if (i < 9) low = Math.Max(low, bars[i]);
            }
            Ease(ref thump, low, dt, 0.01, 0.16);
        }

        // From room position to screen. Depth is how far away it is; smaller is nearer.
        Point Project(double x, double y, double z, out double depth, out double zoom)
        {
            y *= Tall;
            double a = yaw + sway;
            double x1 = x * Math.Cos(a) - z * Math.Sin(a), z1 = x * Math.Sin(a) + z * Math.Cos(a);
            double y2 = y * Math.Cos(pitch) + z1 * Math.Sin(pitch), z2 = z1 * Math.Cos(pitch) - y * Math.Sin(pitch);
            depth = z2 + Away;
            zoom = Away / depth * scale;
            return new Point(middle.X + x1 * zoom, middle.Y - y2 * zoom);
        }
        Point At(double x, double y, double z) { double d, k; return Project(x, y, z, out d, out k); }

        protected override Size MeasureOverride(Size available)
        {
            return new Size(double.IsInfinity(available.Width) ? 300 : available.Width, double.IsInfinity(available.Height) ? 260 : available.Height);
        }

        void Draw()
        {
            double w = ActualWidth, h = ActualHeight;
            if (w < 10 || h < 10) return;
            scale = Fancy ? Math.Min(w / 3.1, h / 3.15) : Math.Min(w / 3.4, h / 2.85);
            middle = new Point(w / 2, Fancy ? h * 0.425 : h / 2 - 4);

            // Same viewpoint for the 3D head as for everything drawn flat
            double box = scale * 0.9, c = Math.Cos(yaw + sway), s = Math.Sin(yaw + sway), cp = Math.Cos(pitch), sp = Math.Sin(pitch);
            head.Viewport = new Rect(middle.X - box / 2, middle.Y - box / 2, box, box);
            camera.FieldOfView = 2 * Math.Atan(box / 2 / scale / Away) * 180 / Math.PI;
            turn.Matrix = new Matrix3D(c, s * sp, -s * cp, 0, 0, cp, sp, 0, s, -c * sp, c * cp, 0, 0, 0, 0, 1);

            double depth, zoom;
            if (Fancy)
            {
                double all = scale * 4;
                stage.Viewport = new Rect(middle.X - all / 2, middle.Y - all / 2, all, all);
                stageCamera.FieldOfView = 2 * Math.Atan(all / 2 / scale / Away) * 180 / Math.PI;
                Project(0, 0, CoverZ, out depth, out zoom);
                stage.Opacity = Math.Max(0.12, Math.Min(1, (depth - Away) * 2));     // turned round to your side of the room, it would block the view
            }
            var order = new List<KeyValuePair<double, int>>();
            for (int i = 0; i < shown.Length && i < spots.Length; i++)
            {
                if (shown[i] < 0.03) continue;
                Project(spots[i].X, spots[i].Y, spots[i].Z, out depth, out zoom);
                order.Add(new KeyValuePair<double, int>(depth, i));
            }
            order.Sort((a, b) => b.Key.CompareTo(a.Key));    // farthest first

            using (DrawingContext d = back.RenderOpen())
            {
                if (Fancy) Bars(d, w, h);
                Room(d);
                if (Fancy)
                {
                    foreach (var o in order) Reflection(d, spots[o.Value], shown[o.Value]);
                    StageBars(d);
                }
            }
            using (DrawingContext d = far.RenderOpen())
                foreach (var o in order) if (o.Key >= Away) Spot(d, spots[o.Value], shown[o.Value]);
            using (DrawingContext d = front.RenderOpen())
            {
                foreach (var o in order) if (o.Key < Away) Spot(d, spots[o.Value], shown[o.Value]);
                Legend(d, w, h);
            }
        }

        void Room(DrawingContext d)
        {
            var ground = new StreamGeometry();
            using (var g = ground.Open())
            {
                g.BeginFigure(At(-1, Floor, -1), true, true);
                g.LineTo(At(1, Floor, -1), true, false); g.LineTo(At(1, Floor, 1), true, false); g.LineTo(At(-1, Floor, 1), true, false);
            }
            if (Fancy) d.PushOpacity(0.75);
            d.DrawGeometry(Ground, null, ground);
            if (Fancy) d.Pop();
            if (Fancy && thump > 0.02)
            {
                d.PushClip(ground);                          // the floor lights up with the bass
                d.PushOpacity(thump * thump);
                d.DrawEllipse(Beat, null, At(0, Floor, 0), scale * (0.7 + thump * 0.6), scale * (0.35 + thump * 0.3));
                d.Pop(); d.Pop();
            }
            for (int i = -1; i <= 1; i++) { d.DrawLine(Grid, At(i * 0.5, Floor, -1), At(i * 0.5, Floor, 1)); d.DrawLine(Grid, At(-1, Floor, i * 0.5), At(1, Floor, i * 0.5)); }
            foreach (double y in new[] { Floor, 1 })
            {
                d.DrawLine(Edge, At(-1, y, -1), At(1, y, -1)); d.DrawLine(Edge, At(1, y, -1), At(1, y, 1));
                d.DrawLine(Edge, At(1, y, 1), At(-1, y, 1)); d.DrawLine(Edge, At(-1, y, 1), At(-1, y, -1));
            }
            foreach (int x in new[] { -1, 1 }) foreach (int z in new[] { -1, 1 }) d.DrawLine(Edge, At(x, Floor, z), At(x, 1, z));
            // Outside the walls, where neither your head nor the sounds cover them
            Label(d, "Front", Fancy ? At(0, CoverHigh + 0.13, CoverZ) : At(0, 1.2, 1)); Label(d, "Behind", At(0, Floor, -1.2));
            Label(d, "Left", At(-1.2, Floor, 0)); Label(d, "Right", At(1.2, Floor, 0));
        }

        void Spot(DrawingContext d, SoundSpot s, double level)
        {
            double depth, zoom;
            Point p = Project(s.X, s.Y, s.Z, out depth, out zoom), foot = At(s.X, Floor, s.Z);
            bool up = s.Y > 0.2;
            double r = (0.035 + (Fancy ? 0.06 : 0.085) * level) * zoom;
            d.PushOpacity(Math.Min(1, level * 2.5));
            d.DrawLine(Stem, p, foot);                       // shows how high it is
            if (!Fancy) d.DrawEllipse(Shade, null, foot, r * 0.8, r * 0.4);
            if (!Fancy)
            {
                d.DrawEllipse(up ? AboveGlow : AroundGlow, null, p, r * 2.6, r * 2.6);
                d.DrawEllipse(up ? Above : Around, null, p, r, r);
            }
            else
            {
                int k = Math.Max(0, Math.Min(Icons.Length - 1, s.Kind));
                d.DrawEllipse(Halo[k], null, p, r * 2.7, r * 2.7);
                d.DrawEllipse(Fill[k], up ? Ring : null, p, r, r);
                if (r > 7) Icon(d, k, p, r * 1.25, Ink, false);
            }
            d.Pop();
        }

        // The polished floor: a pool of coloured light under each sound, and its icon upside down in the shine.
        // The mirror image is pulled closer than in real life, so sounds near the edge still get one.
        void Reflection(DrawingContext d, SoundSpot s, double level)
        {
            double depth, zoom, lift = s.Y - Floor;
            Project(s.X, s.Y, s.Z, out depth, out zoom);
            double r = (0.035 + 0.06 * level) * zoom;
            int k = Math.Max(0, Math.Min(Icons.Length - 1, s.Kind));
            Point foot = At(s.X, Floor, s.Z), p = At(s.X, Floor - lift * 0.5, s.Z);
            double strength = Math.Min(1, level * 2.5);
            d.PushOpacity(strength * 0.75);
            d.DrawEllipse(Halo[k], null, foot, r * 2.4, r * 1.05);
            d.Pop();
            d.PushOpacity(strength * Math.Max(0.1, 0.42 - lift * 0.17));     // the higher the sound, the fainter
            d.DrawEllipse(Halo[k], null, p, r * 2.2, r * 1.9);
            d.DrawEllipse(Fill[k], null, p, r * 0.98, r * 0.86);
            if (r > 7) Icon(d, k, p, r * 1.2, Ink, true);
            d.Pop();
        }

        // A second visualizer, standing in the room under the album cover
        void StageBars(DrawingContext d)
        {
            int n = bars.Length / 2;
            if (n == 0) return;
            d.PushOpacity(Math.Max(0.12, stage.Opacity));
            double span = CoverHalf * 2 + 0.03, step = span / n, wide = step * 0.66, low = Floor + 0.06, tall = CoverLow - 0.07 - low;
            for (int i = 0; i < n; i++)
            {
                double v = Math.Max(bars[i * 2], bars[i * 2 + 1]), x = -span / 2 + i * step + (step - wide) / 2, top = low + 0.02 + v * v * tall;
                var g = new StreamGeometry();
                using (var c = g.Open())
                {
                    c.BeginFigure(At(x, low, CoverZ), true, true);
                    c.LineTo(At(x, top, CoverZ), true, false); c.LineTo(At(x + wide, top, CoverZ), true, false); c.LineTo(At(x + wide, low, CoverZ), true, false);
                }
                d.DrawGeometry(BarBrush, null, g);
            }
            d.Pop();
        }

        static void Icon(DrawingContext d, int kind, Point p, double size, Brush brush, bool upsideDown)
        {
            d.PushTransform(new MatrixTransform(size / 24, 0, 0, upsideDown ? -size / 24 : size / 24, p.X - size / 2, upsideDown ? p.Y + size / 2 : p.Y - size / 2));
            d.DrawGeometry(brush, null, Icons[kind]);
            d.Pop();
        }

        // Bass in the middle, highs towards both sides
        void Bars(DrawingContext d, double w, double h)
        {
            int n = bars.Length;
            if (n == 0) return;
            double step = w / (n * 2), wide = Math.Max(2, step * 0.62), tall = h * 0.145;
            for (int i = 0; i < n * 2; i++)
            {
                int k = i < n ? n - 1 - i : i - n;
                double x = i * step + (step - wide) / 2, y = Math.Max(2, bars[k] * bars[k] * tall), top = h - Math.Max(2, caps[k] * caps[k] * tall) - 5;
                d.DrawRoundedRectangle(BarBrush, null, new Rect(x, h - y, wide, y + 4), wide / 3, wide / 3);
                if (caps[k] > 0.05) d.DrawRectangle(CapBrush, null, new Rect(x, top, wide, 2));
            }
        }

        void Legend(DrawingContext d, double w, double h)
        {
            if (!Fancy)
            {
                double line = h - 14;
                d.DrawEllipse(Around, null, new Point(18, line), 4, 4);
                Text(d, "Around you", 27, line - 8);
                d.DrawEllipse(Above, null, new Point(112, line), 4, 4);
                Text(d, "Above you", 121, line - 8);
                return;
            }
            double x = 30, y = h * 0.5 - 90;
            foreach (int k in new[] { 1, 3, 4, 2, 0, 5 })
            {
                d.DrawEllipse(Fill[k], null, new Point(x + 11, y), 12, 12);
                Icon(d, k, new Point(x + 11, y), 15, Ink, false);
                Text(d, Names[k], x + 32, y - 10);
                y += 34;
            }
            d.DrawEllipse(null, Ring, new Point(x + 11, y), 9, 9);
            Text(d, "Above you", x + 32, y - 10);
            Text(d, "Icons are a guess\nfrom how it sounds", x, y + 24);
        }

        void Label(DrawingContext d, string text, Point p)
        {
            var t = Make(text);
            d.DrawText(t, new Point(p.X - t.Width / 2, p.Y - t.Height / 2));
        }
        void Text(DrawingContext d, string text, double x, double y) { d.DrawText(Make(text), new Point(x, y)); }
        readonly Dictionary<string, FormattedText> made = new Dictionary<string, FormattedText>();
        FormattedText Make(string text)
        {
            FormattedText t;
            if (!made.TryGetValue(text, out t))
                made[text] = t = new FormattedText(text, CultureInfo.CurrentUICulture, FlowDirection.LeftToRight, Face, Fancy ? 15 : 11.5, Muted, VisualTreeHelper.GetDpi(this).PixelsPerDip);
            return t;
        }

        protected override void OnMouseLeftButtonDown(MouseButtonEventArgs e)
        {
            if (e.ClickCount == 2) { yaw = StartYaw; pitch = StartPitch; return; }
            grabbed = e.GetPosition(this);
            turning = CaptureMouse();
        }
        protected override void OnMouseMove(MouseEventArgs e)
        {
            if (!turning) return;
            Point p = e.GetPosition(this);
            double speed = Fancy ? 0.005 : 0.01;
            yaw -= (p.X - grabbed.X) * speed;
            pitch = Math.Max(0.05, Math.Min(1.5, pitch + (p.Y - grabbed.Y) * speed));
            grabbed = p;
        }
        protected override void OnMouseLeftButtonUp(MouseButtonEventArgs e) { ReleaseMouseCapture(); }
        protected override void OnLostMouseCapture(MouseEventArgs e) { turning = false; }
    }
}
