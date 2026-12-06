// Regression tests: the app icon and bulb image must be decodable by WPF.
// A PNG-compressed .ico made the window Icon fail with "The image is unrecognized" and crashed start-up.
using System.Windows.Media.Imaging;
using Xunit;

namespace OmronBP.Tests;

public class IconTests
{
    /// <summary>Walks up from the test output folder to the OmronBP app project folder.</summary>
    private static string AppDir()
    {
        var d = new DirectoryInfo(AppContext.BaseDirectory);
        while (d != null && !File.Exists(Path.Combine(d.FullName, "OmronBP", "OmronBP.csproj"))) d = d.Parent;
        Assert.NotNull(d);
        return Path.Combine(d!.FullName, "OmronBP");
    }

    [Fact]
    public void AppIconDecodesInWpfWithAllSizes()
    {
        using var s = File.OpenRead(Path.Combine(AppDir(), "omronbp.ico"));
        var dec = new IconBitmapDecoder(s, BitmapCreateOptions.PreservePixelFormat, BitmapCacheOption.OnLoad);
        var sizes = dec.Frames.Select(f => f.PixelWidth).ToHashSet();
        foreach (var n in new[] { 16, 32, 48, 256 }) Assert.Contains(n, sizes);
    }

    [Fact]
    public void BulbImageDecodes()
    {
        using var s = File.OpenRead(Path.Combine(AppDir(), "bulb.png"));
        var dec = BitmapDecoder.Create(s, BitmapCreateOptions.None, BitmapCacheOption.OnLoad);
        Assert.True(dec.Frames[0].PixelWidth > 0);
    }
}
