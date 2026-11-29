using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;

namespace AddinLoader.Core
{
    /// <summary>Builds of one add-in loaded by this Revit process.</summary>
    public sealed class AddinShadowUsage
    {
        public AddinShadowUsage(string name, int builds, long bytes)
        {
            Name = name;
            Builds = builds;
            Bytes = bytes;
        }

        /// <summary>Name of the add-in's shadow folder (the main assembly's file name).</summary>
        public string Name { get; }
        public int Builds { get; }
        public long Bytes { get; }
    }

    /// <summary>
    /// How many builds this Revit process has piled up. .NET can't unload assemblies, so every build
    /// stays in memory and its shadow copy stays on disk until Revit restarts.
    /// </summary>
    public sealed class ShadowUsage
    {
        public ShadowUsage(IReadOnlyList<AddinShadowUsage> addins, bool overThreshold)
        {
            Addins = addins;
            IsOverThreshold = overThreshold;
        }

        public IReadOnlyList<AddinShadowUsage> Addins { get; }
        public int Builds => Addins.Sum(a => a.Builds);
        public long Bytes => Addins.Sum(a => a.Bytes);
        public bool IsOverThreshold { get; }

        /// <summary>One line for the Application Loader, e.g. "14 builds loaded this session, 1.3 GB of copies."</summary>
        public string Summary
        {
            get
            {
                var text = $"{Builds} build{(Builds == 1 ? "" : "s")} loaded this session, {FormatBytes(Bytes)} of copies.";
                return IsOverThreshold ? text + " Restart Revit to free them." : text;
            }
        }

        public static string FormatBytes(long bytes)
        {
            string[] units = { "bytes", "KB", "MB", "GB", "TB" };
            double value = bytes;
            var unit = 0;
            while (value >= 1024 && unit < units.Length - 1)
            {
                value /= 1024;
                unit++;
            }
            if (unit == 0)
                return bytes.ToString(CultureInfo.InvariantCulture) + " bytes";
            // KB and MB as whole numbers, GB and TB with one decimal ("1.3 GB").
            return value.ToString(unit <= 2 ? "0" : "0.0", CultureInfo.InvariantCulture) + " " + units[unit];
        }
    }

    /// <summary>
    /// Measures the shadow folders of this Revit process (folders named <c>&lt;pid&gt;_&lt;n&gt;</c>, see
    /// <see cref="ShadowLoader.ProcessFolderPrefix"/>). Every load writes exactly one such folder and never
    /// changes it afterwards, so each folder's size is measured once and cached; measuring after every
    /// load only enumerates folder names.
    /// </summary>
    public sealed class ShadowUsageMonitor
    {
        /// <summary>Warn once this many builds are loaded in one session.</summary>
        public const int BuildsWarningThreshold = 25;

        /// <summary>Warn once the shadow copies of one session use this much disk (2 GB).</summary>
        public const long BytesWarningThreshold = 2L * 1024 * 1024 * 1024;

        static readonly object SessionSync = new object();
        static ShadowUsageMonitor session;

        readonly object sync = new object();
        readonly Dictionary<string, long> folderSizes = new Dictionary<string, long>(StringComparer.OrdinalIgnoreCase);
        readonly int buildsThreshold;
        readonly long bytesThreshold;
        bool warned;

        public ShadowUsageMonitor(string shadowRoot, string processFolderPrefix,
            int buildsThreshold = BuildsWarningThreshold, long bytesThreshold = BytesWarningThreshold)
        {
            ShadowRoot = shadowRoot;
            ProcessFolderPrefix = processFolderPrefix;
            this.buildsThreshold = buildsThreshold;
            this.bytesThreshold = bytesThreshold;
        }

        /// <summary>The monitor for this Revit process and <see cref="LoaderSettings.ShadowRoot"/>.</summary>
        public static ShadowUsageMonitor Session
        {
            get
            {
                lock (SessionSync)
                    return session ?? (session = new ShadowUsageMonitor(LoaderSettings.ShadowRoot, ShadowLoader.ProcessFolderPrefix));
            }
        }

        public string ShadowRoot { get; }
        public string ProcessFolderPrefix { get; }

        /// <summary>The last measurement, or null before the first one.</summary>
        public ShadowUsage Current { get; private set; }

        /// <summary>
        /// Measures the shadow folders and logs a warning the first time a threshold is crossed.
        /// Never throws: on failure the previous measurement is kept.
        /// </summary>
        public ShadowUsage Measure()
        {
            try
            {
                ShadowUsage usage;
                string warning;
                lock (sync)
                {
                    usage = MeasureCore();
                    warning = TakeWarning(usage);
                    Current = usage;
                }
                if (warning != null)
                    Log.Info(warning);
                return usage;
            }
            catch (Exception ex)
            {
                Log.Error("Could not measure the shadow copies.", ex);
                return Current;
            }
        }

        ShadowUsage MeasureCore()
        {
            var addins = new List<AddinShadowUsage>();
            var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            if (Directory.Exists(ShadowRoot))
            {
                foreach (var addinDirectory in Directory.GetDirectories(ShadowRoot).OrderBy(d => d, StringComparer.OrdinalIgnoreCase))
                {
                    var builds = 0;
                    long bytes = 0;
                    foreach (var buildDirectory in Directory.GetDirectories(addinDirectory))
                    {
                        if (!Path.GetFileName(buildDirectory).StartsWith(ProcessFolderPrefix, StringComparison.OrdinalIgnoreCase))
                            continue;
                        seen.Add(buildDirectory);
                        if (!folderSizes.TryGetValue(buildDirectory, out var size))
                        {
                            size = FolderSize(buildDirectory);
                            if (size < 0)
                                continue; // vanished or unreadable; try again next time
                            folderSizes[buildDirectory] = size;
                        }
                        builds++;
                        bytes += size;
                    }
                    if (builds > 0)
                        addins.Add(new AddinShadowUsage(Path.GetFileName(addinDirectory), builds, bytes));
                }
            }
            foreach (var gone in folderSizes.Keys.Where(k => !seen.Contains(k)).ToList())
                folderSizes.Remove(gone);

            var total = addins.Sum(a => a.Builds);
            var totalBytes = addins.Sum(a => a.Bytes);
            return new ShadowUsage(addins, total >= buildsThreshold || totalBytes >= bytesThreshold);
        }

        /// <summary>The warning to log the first time a threshold is crossed in this session, otherwise null.</summary>
        internal string TakeWarning(ShadowUsage usage)
        {
            if (warned || !usage.IsOverThreshold)
                return null;
            warned = true;
            return $"WARNING: {usage.Builds} build{(usage.Builds == 1 ? " is" : "s are")} loaded in this Revit session and the copies use {ShadowUsage.FormatBytes(usage.Bytes)} "
                   + $"in {ShadowRoot}. .NET can't unload them; restart Revit to free the memory and the disk space.";
        }

        /// <summary>Total size of the files in a folder, or -1 when it can't be read.</summary>
        static long FolderSize(string directory)
        {
            try
            {
                return new DirectoryInfo(directory).EnumerateFiles("*", SearchOption.AllDirectories).Sum(f => f.Length);
            }
            catch (IOException) { return -1; }
            catch (UnauthorizedAccessException) { return -1; }
        }
    }
}
