// A head wearing orange AirPods Max, as a real 3D model built from simple shapes.
using System;
using System.Collections.Generic;
using System.Windows.Media;
using System.Windows.Media.Media3D;

namespace SimplePlayer
{
    static class HeadModel
    {
        // x is right, y is up, z is towards the back of the head (WPF's way round)
        public static Model3DGroup Build()
        {
            var g = new Model3DGroup();
            Material skin = Paint(0x8D, 0x95, 0xA3, 30, 0.15), shell = Paint(0xF4, 0x7B, 0x45, 60, 0.55), cushion = Paint(0xC9, 0x5A, 0x2E, 8, 0.05),
                steel = Paint(0xFF, 0xA2, 0x73, 90, 0.9), mesh = Paint(0xE8, 0x74, 0x43, 10, 0.1), crown = Paint(0xFF, 0xC2, 0xA0, 90, 1);

            g.Children.Add(Shape(Blob(0, 0, 0, 0.118, 0.158, 0.138, 1, 1), skin));
            g.Children.Add(Shape(Blob(0, -0.02, -0.142, 0.018, 0.03, 0.026, 1, 1), skin));                  // nose
            g.Children.Add(Shape(Tube(new[] { P(0, -0.10, 0.02), P(0, -0.20, 0.025), P(0, -0.235, 0.03) }, 0.056, 0.056, 20), skin));

            foreach (int side in new[] { -1, 1 })
            {
                g.Children.Add(Shape(Blob(side * 0.122, -0.005, 0, 0.022, 0.082, 0.066, 0.55, 0.75), cushion));
                g.Children.Add(Shape(Blob(side * 0.152, -0.005, 0, 0.026, 0.088, 0.071, 0.5, 0.72), shell));
                // Steel arm sliding out of the cup
                g.Children.Add(Shape(Tube(new[] { P(side * 0.156, 0.06, 0), P(side * 0.158, 0.105, 0), P(side * 0.152, 0.14, 0) }, 0.0065, 0.0065, 10), steel));
            }
            // Digital Crown and the button beside it, on top of the right cup
            g.Children.Add(Shape(Tube(new[] { P(0.156, 0.07, 0.036), P(0.157, 0.091, 0.041) }, 0.0095, 0.0095, 14), crown));
            g.Children.Add(Shape(Blob(0.157, 0.078, -0.034, 0.006, 0.006, 0.017, 0.6, 0.8), crown));

            // Headband: a soft steel frame with the knit canopy stretched inside it
            var front = new List<Point3D>(); var back = new List<Point3D>(); var middle = new List<Point3D>();
            for (int i = 0; i <= 36; i++)
            {
                double a = Math.PI * i / 36, open = Math.Pow(Math.Sin(a), 0.6);
                double x = Math.Cos(a) * 0.152, y = 0.14 + Math.Sin(a) * 0.082;
                front.Add(P(x, y, -0.036 * open)); back.Add(P(x, y, 0.036 * open));
                if (i > 3 && i < 33) middle.Add(P(x * 0.985, y - 0.006 * open, 0));
            }
            g.Children.Add(Shape(Tube(front, 0.0075, 0.0075, 10), steel));
            g.Children.Add(Shape(Tube(back, 0.0075, 0.0075, 10), steel));
            g.Children.Add(Shape(Tube(middle, 0.004, 0.031, 12), mesh));
            g.Freeze();
            return g;
        }

        static Point3D P(double x, double y, double z) { return new Point3D(x, y, z); }

        static Material Paint(byte r, byte g, byte b, double shine, double gloss)
        {
            var m = new MaterialGroup();
            m.Children.Add(new DiffuseMaterial(new SolidColorBrush(Color.FromRgb(r, g, b))));
            byte s = (byte)(gloss * 170);
            m.Children.Add(new SpecularMaterial(new SolidColorBrush(Color.FromRgb(s, s, s)), shine));
            return m;
        }

        static GeometryModel3D Shape(MeshGeometry3D mesh, Material m) { return new GeometryModel3D(mesh, m) { BackMaterial = m }; }

        // A sphere, or with smaller numbers for "round" and "face" a softened box, like the ear cups.
        static MeshGeometry3D Blob(double cx, double cy, double cz, double rx, double ry, double rz, double round, double face)
        {
            const int Rows = 22, Cols = 36;
            var m = new MeshGeometry3D();
            for (int i = 0; i <= Rows; i++)
                for (int j = 0; j <= Cols; j++)
                {
                    double u = Math.PI * i / Rows - Math.PI / 2, v = 2 * Math.PI * j / Cols;
                    double c = Pow(Math.Cos(u), round);
                    m.Positions.Add(P(cx + rx * Pow(Math.Sin(u), round), cy + ry * c * Pow(Math.Sin(v), face), cz + rz * c * Pow(Math.Cos(v), face)));
                    var n = new Vector3D(Pow(Math.Sin(u), 2 - round) / rx, Pow(Math.Cos(u), 2 - round) * Pow(Math.Sin(v), 2 - face) / ry, Pow(Math.Cos(u), 2 - round) * Pow(Math.Cos(v), 2 - face) / rz);
                    n.Normalize();
                    m.Normals.Add(n);
                }
            Stitch(m, Rows, Cols);
            return m;
        }
        static double Pow(double v, double p) { return Math.Sign(v) * Math.Pow(Math.Abs(v), p); }

        // A pipe along a path; "thick" is its size across the bend, "wide" its size front to back.
        static MeshGeometry3D Tube(IList<Point3D> path, double thick, double wide, int around)
        {
            var m = new MeshGeometry3D();
            for (int i = 0; i < path.Count; i++)
            {
                Vector3D along = path[Math.Min(i + 1, path.Count - 1)] - path[Math.Max(i - 1, 0)];
                along.Normalize();
                Vector3D across = Vector3D.CrossProduct(along, new Vector3D(0, 0, 1)); across.Normalize();
                Vector3D deep = Vector3D.CrossProduct(across, along); deep.Normalize();
                for (int j = 0; j <= around; j++)
                {
                    double a = 2 * Math.PI * j / around;
                    m.Positions.Add(path[i] + across * Math.Cos(a) * thick + deep * Math.Sin(a) * wide);
                    var n = across * (Math.Cos(a) / thick) + deep * (Math.Sin(a) / wide);
                    n.Normalize();
                    m.Normals.Add(n);
                }
            }
            Stitch(m, path.Count - 1, around);
            return m;
        }

        static void Stitch(MeshGeometry3D m, int rows, int cols)
        {
            for (int i = 0; i < rows; i++)
                for (int j = 0; j < cols; j++)
                {
                    int a = i * (cols + 1) + j, b = a + cols + 1;
                    foreach (int k in new[] { a, b, a + 1, a + 1, b, b + 1 }) m.TriangleIndices.Add(k);
                }
        }
    }
}
