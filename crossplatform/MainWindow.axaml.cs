using System.Text.Json;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Interactivity;
using Avalonia.Platform.Storage;
using Avalonia.Threading;

namespace SunoForge;

public partial class MainWindow : Window
{
    private readonly List<RowItem> _rows = new();
    private readonly List<string> _metaFiles = new();
    private string? _outDir;
    private bool _busy;

    public MainWindow()
    {
        InitializeComponent();
        BitrateBox.ItemsSource = EncodeModes.Options.Select(o => o.Label).ToList();
        LoadSettings();
        TrackList.ItemsSource = _rows;
        Repair();
    }

    // MARK: réglages

    private static string SettingsPath()
    {
        var dir = Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "SunoForge");
        Directory.CreateDirectory(dir);
        return Path.Combine(dir, "settings.json");
    }

    private void LoadSettings()
    {
        try
        {
            using var doc = JsonDocument.Parse(File.ReadAllText(SettingsPath()));
            var o = doc.RootElement;
            if (o.TryGetProperty("outDir", out var od)) _outDir = od.GetString();
            if (o.TryGetProperty("bitrateIdx", out var bi)) BitrateBox.SelectedIndex = bi.GetInt32();
            if (o.TryGetProperty("rename", out var rn)) RenameCheck.IsChecked = rn.GetBoolean();
        }
        catch { }
        if (BitrateBox.SelectedIndex < 0) BitrateBox.SelectedIndex = 0;
        if (string.IsNullOrEmpty(_outDir))
            _outDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyMusic), "SunoForge");
        UpdateOutputLabel();
    }

    private void SaveSettings()
    {
        try
        {
            var json = JsonSerializer.Serialize(new
            {
                outDir = _outDir, bitrateIdx = BitrateBox.SelectedIndex,
                rename = RenameCheck.IsChecked == true,
            });
            File.WriteAllText(SettingsPath(), json);
        }
        catch { }
    }

    private void UpdateOutputLabel() => OutputLabel.Text = "Sortie : " + (_outDir ?? "—");

    // MARK: ajout de fichiers

    private async void OnAddAudio(object? sender, RoutedEventArgs e)
    {
        var files = await StorageProvider.OpenFilePickerAsync(new FilePickerOpenOptions
        {
            Title = "Fichiers audio", AllowMultiple = true,
        });
        int n = 0;
        foreach (var f in files)
        {
            var p = f.TryGetLocalPath();
            if (p != null && Matcher.AudioExts.Contains(Path.GetExtension(p).TrimStart('.'))) { AddAudio(p); n++; }
        }
        Log($"+ {n} fichier(s) audio");
        Repair();
    }

    private async void OnAddMeta(object? sender, RoutedEventArgs e)
    {
        var files = await StorageProvider.OpenFilePickerAsync(new FilePickerOpenOptions
        {
            Title = "Fichiers de métadonnées", AllowMultiple = true,
        });
        int n = 0;
        foreach (var f in files)
        {
            var p = f.TryGetLocalPath();
            if (p != null && Matcher.MetaExts.Contains(Path.GetExtension(p).TrimStart('.'))) { _metaFiles.Add(p); n++; }
        }
        Log($"+ {n} fichier(s) de métadonnées");
        Repair();
    }

    private async void OnPickOutput(object? sender, RoutedEventArgs e)
    {
        var folders = await StorageProvider.OpenFolderPickerAsync(new FolderPickerOpenOptions
        {
            Title = "Dossier de sortie des MP3", AllowMultiple = false,
        });
        var p = folders.Count > 0 ? folders[0].TryGetLocalPath() : null;
        if (string.IsNullOrEmpty(p)) return;
        _outDir = p;
        UpdateOutputLabel();
        SaveSettings();
    }

    private void AddAudio(string path)
    {
        if (_rows.Any(r => r.Audio == path)) return;
        _rows.Add(new RowItem { Audio = path });
    }

    private void IngestDirectory(string dir)
    {
        string[] entries;
        try { entries = Directory.GetFiles(dir); } catch { return; }
        foreach (var f in entries)
        {
            var ext = Path.GetExtension(f).TrimStart('.').ToLowerInvariant();
            if (Matcher.AudioExts.Contains(ext)) AddAudio(f);
            else if (Matcher.MetaExts.Contains(ext)) _metaFiles.Add(f);
        }
    }

    private void OnDragOver(object? sender, DragEventArgs e)
        => e.DragEffects = GetDroppedPaths(e).Count > 0 ? DragDropEffects.Copy : DragDropEffects.None;

    private static List<string> GetDroppedPaths(DragEventArgs e)
    {
        var items = e.Data.GetFiles();
        if (items == null) return new List<string>();
        return items.Select(i => i.TryGetLocalPath())
                    .Where(p => !string.IsNullOrEmpty(p))
                    .Select(p => p!).ToList();
    }

    private void OnDrop(object? sender, DragEventArgs e)
    {
        var paths = GetDroppedPaths(e);
        if (paths.Count == 0) return;
        int n = 0;
        foreach (var p in paths)
        {
            if (string.IsNullOrEmpty(p)) continue;
            if (Directory.Exists(p)) { IngestDirectory(p); n++; continue; }
            var ext = System.IO.Path.GetExtension(p).TrimStart('.').ToLowerInvariant();
            if (Matcher.AudioExts.Contains(ext)) { AddAudio(p); n++; }
            else if (Matcher.MetaExts.Contains(ext)) { _metaFiles.Add(p); n++; }
        }
        Log($"+ {n} élément(s) déposé(s)");
        Repair();
    }

    private void Repair()
    {
        var pairs = Matcher.PairTracks(_rows.Select(r => r.Audio), _metaFiles).ToDictionary(p => p.Audio, p => p.Meta);
        foreach (var r in _rows)
        {
            r.Meta = pairs.TryGetValue(r.Audio, out var m) ? m : r.Meta;
            r.Refresh();
        }
        int withMeta = _rows.Count(r => r.Meta != null);
        StatusLabel.Text = $"{_rows.Count} piste(s) — {withMeta} avec métadonnées.";
    }

    private void Log(string s)
    {
        LogBox.Text += $"[{DateTime.Now:HH:mm:ss}] {s}\n";
        LogBox.CaretIndex = LogBox.Text.Length;
    }

    // MARK: conversion

    private async void OnConvert(object? sender, RoutedEventArgs e)
    {
        if (_busy) return;
        if (_rows.Count == 0) { StatusLabel.Text = "Ajoutez d'abord des fichiers audio."; return; }
        if (string.IsNullOrEmpty(_outDir)) { StatusLabel.Text = "Choisissez un dossier de sortie."; return; }
        Directory.CreateDirectory(_outDir);
        SaveSettings();
        _busy = true;
        ConvertButton.IsEnabled = false;
        ConvertButton.Content = "Conversion…";
        Progress.Value = 0;

        var mode = EncodeModes.Options[Math.Max(0, BitrateBox.SelectedIndex)].Mode;
        bool rename = RenameCheck.IsChecked == true;
        var dir = _outDir;
        var work = _rows.ToList();
        int ok = 0, fail = 0;

        for (int i = 0; i < work.Count; i++)
        {
            var row = work[i];
            row.Status = "en cours…"; row.Refresh();
            StatusLabel.Text = $"Piste {i + 1}/{work.Count} : {row.FileName}";
            int idx = i, count = work.Count;
            var progress = new Progress<(double F, string Phase)>(p =>
                Progress.Value = (idx + p.F) * 100.0 / count);
            try
            {
                var res = await Task.Run(() => Converter.ConvertTrack(row.Audio, row.Meta, dir, mode, rename, progress));
                ok++;
                row.Status = "✓ " + Path.GetFileName(res.Output);
                Log("✓ " + Path.GetFileName(res.Output)
                    + (res.MetaOk ? "" : "  (sans métadonnées)")
                    + (res.CoverOk ? "" : "  (pochette absente)"));
            }
            catch (Exception ex)
            {
                fail++;
                row.Status = "✗ erreur";
                Log($"✗ {row.FileName} : {ex.Message}");
            }
            row.Refresh();
        }

        Progress.Value = 100;
        StatusLabel.Text = $"Terminé : {ok} MP3 généré(s)" + (fail > 0 ? $", {fail} échec(s)" : "") + ".";
        ConvertButton.IsEnabled = true;
        ConvertButton.Content = "Convertir";
        _busy = false;
    }
}
