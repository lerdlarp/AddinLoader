using System;
using System.IO;
using System.Linq;
using AddinLoader.Core;
using Xunit;

namespace AddinLoader.Tests
{
    public sealed class ShadowUsageTests : IDisposable
    {
        const string Prefix = "4242_";
        readonly string root = Path.Combine(Path.GetTempPath(), "AddinLoaderTests", Guid.NewGuid().ToString("N"));

        public void Dispose()
        {
            try { Directory.Delete(root, true); } catch { }
        }

        string MakeBuild(string addin, string folder, params int[] fileSizes)
        {
            var directory = Path.Combine(root, addin, folder);
            Directory.CreateDirectory(directory);
            for (var i = 0; i < fileSizes.Length; i++)
            {
                // Every second file goes into a sub-folder (satellite resources, runtimes\...).
                var target = i % 2 == 0 ? directory : Directory.CreateDirectory(Path.Combine(directory, "de")).FullName;
                File.WriteAllBytes(Path.Combine(target, $"file{i}.dll"), new byte[fileSizes[i]]);
            }
            return directory;
        }

        [Fact]
        public void Counts_only_this_process_builds_per_addin_and_in_total()
        {
            MakeBuild("Alpha", Prefix + "1", 100, 50);
            MakeBuild("Alpha", Prefix + "3", 200);
            MakeBuild("Beta", Prefix + "2", 10);
            MakeBuild("Beta", "42420_1", 1000); // another process whose id starts with the same digits
            MakeBuild("Gamma", "17_1", 1000);   // another process only

            var usage = new ShadowUsageMonitor(root, Prefix).Measure();

            Assert.Equal(3, usage.Builds);
            Assert.Equal(360, usage.Bytes);
            Assert.Equal(new[] { "Alpha", "Beta" }, usage.Addins.Select(a => a.Name));
            Assert.Equal(2, usage.Addins[0].Builds);
            Assert.Equal(350, usage.Addins[0].Bytes);
            Assert.Equal(1, usage.Addins[1].Builds);
            Assert.Equal(10, usage.Addins[1].Bytes);
            Assert.False(usage.IsOverThreshold);
        }

        [Fact]
        public void Missing_shadow_root_measures_nothing()
        {
            var monitor = new ShadowUsageMonitor(Path.Combine(root, "missing"), Prefix);
            Assert.Null(monitor.Current);

            var usage = monitor.Measure();

            Assert.Same(usage, monitor.Current);
            Assert.Equal(0, usage.Builds);
            Assert.Equal(0, usage.Bytes);
            Assert.Empty(usage.Addins);
        }

        [Fact]
        public void Folder_sizes_are_cached_new_folders_added_and_deleted_ones_dropped()
        {
            var first = MakeBuild("Alpha", Prefix + "1", 100);
            var monitor = new ShadowUsageMonitor(root, Prefix);
            Assert.Equal(100, monitor.Measure().Bytes);

            // A written build folder never changes, so it is not measured again.
            File.WriteAllBytes(Path.Combine(first, "late.dll"), new byte[5000]);
            MakeBuild("Alpha", Prefix + "2", 30);
            var usage = monitor.Measure();
            Assert.Equal(2, usage.Builds);
            Assert.Equal(130, usage.Bytes);

            Directory.Delete(first, true);
            usage = monitor.Measure();
            Assert.Equal(1, usage.Builds);
            Assert.Equal(30, usage.Bytes);

            // Recreated under the same name: measured afresh.
            MakeBuild("Alpha", Prefix + "1", 7);
            Assert.Equal(37, monitor.Measure().Bytes);
        }

        [Fact]
        public void Build_threshold_warns_once_per_session()
        {
            var monitor = new ShadowUsageMonitor(root, Prefix, buildsThreshold: 2, bytesThreshold: long.MaxValue);
            MakeBuild("Alpha", Prefix + "1", 1);
            var below = monitor.Measure();
            Assert.False(below.IsOverThreshold);
            Assert.DoesNotContain("Restart", below.Summary);

            MakeBuild("Alpha", Prefix + "2", 1);
            var over = new ShadowUsageMonitor(root, Prefix, 2, long.MaxValue).Measure();
            Assert.True(over.IsOverThreshold);
            Assert.EndsWith("Restart Revit to free them.", over.Summary);

            var warning = monitor.TakeWarning(over);
            Assert.Contains("2 builds are loaded", warning);

            MakeBuild("Alpha", Prefix + "3", 1);
            var later = monitor.Measure();
            Assert.True(later.IsOverThreshold);
            Assert.Null(monitor.TakeWarning(later)); // warned already
        }

        [Fact]
        public void Measure_takes_the_warning_itself()
        {
            var monitor = new ShadowUsageMonitor(root, Prefix, buildsThreshold: int.MaxValue, bytesThreshold: 2048);
            MakeBuild("Alpha", Prefix + "1", 1024, 1024);

            var usage = monitor.Measure(); // crosses the byte threshold and logs the warning

            Assert.True(usage.IsOverThreshold);
            Assert.Null(monitor.TakeWarning(usage));
        }

        [Fact]
        public void Warning_names_the_numbers()
        {
            var monitor = new ShadowUsageMonitor(root, Prefix, buildsThreshold: int.MaxValue, bytesThreshold: 2048);

            var warning = monitor.TakeWarning(new ShadowUsage(new[] { new AddinShadowUsage("Alpha", 1, 3L * 1024 * 1024 * 1024) }, true));

            Assert.StartsWith("WARNING: 1 build is loaded in this Revit session and the copies use 3.0 GB", warning);
            Assert.Contains("restart Revit", warning);
        }

        [Theory]
        [InlineData(0, "0 bytes")]
        [InlineData(1023, "1023 bytes")]
        [InlineData(1536, "2 KB")]
        [InlineData(45L * 1024 * 1024, "45 MB")]
        [InlineData(1395864371L, "1.3 GB")]
        [InlineData(3L * 1024 * 1024 * 1024 * 1024, "3.0 TB")]
        public void Formats_sizes(long bytes, string expected)
        {
            Assert.Equal(expected, ShadowUsage.FormatBytes(bytes));
        }

        [Fact]
        public void Summary_reads_as_one_short_line()
        {
            var usage = new ShadowUsage(new[]
            {
                new AddinShadowUsage("Alpha", 13, 1024L * 1024 * 1024),
                new AddinShadowUsage("Beta", 1, 300L * 1024 * 1024),
            }, overThreshold: false);

            Assert.Equal("14 builds loaded this session, 1.3 GB of copies.", usage.Summary);
            Assert.Equal("1 build loaded this session, 0 bytes of copies.",
                new ShadowUsage(new[] { new AddinShadowUsage("Alpha", 1, 0) }, false).Summary);
        }

        [Fact]
        public void Default_thresholds()
        {
            Assert.Equal(25, ShadowUsageMonitor.BuildsWarningThreshold);
            Assert.Equal(2L * 1024 * 1024 * 1024, ShadowUsageMonitor.BytesWarningThreshold);
            Assert.Equal(ShadowLoader.ProcessFolderPrefix, ShadowUsageMonitor.Session.ProcessFolderPrefix);
            Assert.Equal(LoaderSettings.ShadowRoot, ShadowUsageMonitor.Session.ShadowRoot);
        }
    }
}
