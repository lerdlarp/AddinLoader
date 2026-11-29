using System;
using System.IO;
using AddinLoader.Core;
using Xunit;

namespace AddinLoader.Tests
{
    public sealed class BuildReadinessTests : IDisposable
    {
        readonly string root = Path.Combine(Path.GetTempPath(), "AddinLoaderTests", Guid.NewGuid().ToString("N"));
        string Build => Path.Combine(root, "bin", "Debug");
        string Main => Path.Combine(Build, "Gamma.dll");

        public void Dispose()
        {
            try { Directory.Delete(root, true); } catch { }
        }

        [Fact]
        public void A_finished_build_is_ready()
        {
            TestAssemblies.Build(Build, "Gamma", "GammaLib", 1);
            Assert.Null(BuildOutput.CheckReady(Main));
        }

        [Fact]
        public void A_missing_assembly_is_not_ready()
        {
            Directory.CreateDirectory(Build);
            Assert.NotNull(BuildOutput.CheckReady(Main));
        }

        [Fact]
        public void A_truncated_main_assembly_is_not_ready()
        {
            TestAssemblies.Build(Build, "Gamma", "GammaLib", 1);
            var bytes = File.ReadAllBytes(Main);
            File.WriteAllBytes(Main, bytes.AsSpan(0, 64).ToArray());

            Assert.Contains("incomplete", BuildOutput.CheckReady(Main));
        }

        [Fact]
        public void A_file_still_open_for_writing_is_not_ready()
        {
            TestAssemblies.Build(Build, "Gamma", "GammaLib", 1);
            using (new FileStream(Path.Combine(Build, "GammaLib.dll"), FileMode.Open, FileAccess.ReadWrite, FileShare.None))
                Assert.Contains("GammaLib.dll", BuildOutput.CheckReady(Main));

            Assert.Null(BuildOutput.CheckReady(Main));
        }

        [Fact]
        public void Retries_back_off_then_give_up()
        {
            var retry = new ReloadRetry();
            var now = new DateTime(2026, 1, 1, 0, 0, 0, DateTimeKind.Utc);
            Assert.False(retry.TakeDue(now));

            Assert.True(retry.ScheduleNext(now));
            Assert.False(retry.TakeDue(now + ReloadRetry.Delays[0] - TimeSpan.FromMilliseconds(1)));
            Assert.True(retry.TakeDue(now + ReloadRetry.Delays[0]));
            Assert.False(retry.TakeDue(now + ReloadRetry.Delays[0])); // only once

            for (var i = 1; i < ReloadRetry.Delays.Length; i++)
                Assert.True(retry.ScheduleNext(now));
            Assert.Equal(ReloadRetry.Delays.Length, retry.Attempts);
            Assert.False(retry.ScheduleNext(now));
            Assert.False(retry.IsScheduled);

            retry.Reset();
            Assert.Equal(0, retry.Attempts);
            Assert.True(retry.ScheduleNext(now));
        }

        [Fact]
        public void Settings_survive_a_save_over_an_existing_file()
        {
            var path = Path.Combine(root, "settings.2025.xml");
            new LoaderSettings { Assemblies = { @"C:\a\One.dll" }, AutoReload = false }.SaveTo(path);
            new LoaderSettings { Assemblies = { @"C:\a\One.dll", @"C:\b\Two.dll" } }.SaveTo(path);

            var loaded = LoaderSettings.LoadFrom(path);
            Assert.Equal(new[] { @"C:\a\One.dll", @"C:\b\Two.dll" }, loaded.Assemblies);
            Assert.True(loaded.AutoReload);
            Assert.Empty(Directory.GetFiles(root, "*.tmp"));
        }

        [Fact]
        public void Settings_load_from_an_interrupted_save()
        {
            var path = Path.Combine(root, "settings.2025.xml");
            new LoaderSettings { Assemblies = { @"C:\a\One.dll" } }.SaveTo(path);
            File.Move(path, path + ".4242.tmp");

            Assert.Equal(new[] { @"C:\a\One.dll" }, LoaderSettings.LoadFrom(path).Assemblies);
        }

        [Fact]
        public void A_missing_output_folder_is_not_ready()
        {
            Assert.NotNull(BuildOutput.CheckReady(Path.Combine(root, "gone", "Gamma.dll")));
        }
    }
}
