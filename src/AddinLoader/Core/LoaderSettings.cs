using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Xml.Serialization;

namespace AddinLoader.Core
{
    /// <summary>Settings saved per Revit version in %AppData%\AddinLoader.</summary>
    public sealed class LoaderSettings
    {
        /// <summary>Add-in assemblies shown in the Application Loader (loaded on Revit startup).</summary>
        public List<string> Assemblies { get; set; } = new List<string>();

        /// <summary>Reload an add-in automatically as soon as a new build is written.</summary>
        public bool AutoReload { get; set; } = true;

        /// <summary>Last executed command, used by "Application Loader (Faceless)".</summary>
        public string LastCommandAssembly { get; set; }
        public string LastCommandType { get; set; }

        public static string Root =>
            Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "AddinLoader");

        public static string ShadowRoot =>
            Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "AddinLoader", "Shadow");

        static string FilePath(string revitVersion) => Path.Combine(Root, $"settings.{revitVersion}.xml");

        public static LoaderSettings Load(string revitVersion) => LoadFrom(FilePath(revitVersion));

        internal static LoaderSettings LoadFrom(string path)
        {
            try
            {
                if (!File.Exists(path))
                {
                    // A save was interrupted after the old file was removed: use the newest temporary file.
                    var directory = Path.GetDirectoryName(path);
                    var newest = Directory.Exists(directory)
                        ? new DirectoryInfo(directory).GetFiles(Path.GetFileName(path) + ".*.tmp")
                            .OrderByDescending(f => f.LastWriteTimeUtc).FirstOrDefault()
                        : null;
                    if (newest != null)
                        path = newest.FullName;
                }
                if (File.Exists(path))
                {
                    using (var stream = File.OpenRead(path))
                        return (LoaderSettings)new XmlSerializer(typeof(LoaderSettings)).Deserialize(stream);
                }
            }
            catch (Exception ex)
            {
                Log.Error("Could not read settings, using defaults.", ex);
            }
            return new LoaderSettings();
        }

        public void Save(string revitVersion) => SaveTo(FilePath(revitVersion));

        /// <summary>
        /// Writes a temporary file first and then swaps it in, so a crash or a full disk while
        /// saving never leaves an empty settings file (which would lose the list of add-ins).
        /// </summary>
        internal void SaveTo(string path)
        {
            try
            {
                Directory.CreateDirectory(Path.GetDirectoryName(path));
                // Per process, so two Revit sessions of the same version never share a temporary file.
                var temp = $"{path}.{Process.GetCurrentProcess().Id}.tmp";
                using (var stream = File.Create(temp))
                    new XmlSerializer(typeof(LoaderSettings)).Serialize(stream, this);
                if (File.Exists(path))
                    File.Replace(temp, path, null);
                else
                    File.Move(temp, path);
            }
            catch (Exception ex)
            {
                Log.Error("Could not save settings.", ex);
            }
        }
    }
}
