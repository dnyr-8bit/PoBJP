// PoB-JP.exe : Python/PowerShell非使用のC#インストーラ
using System;
using System.Collections.Generic;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Text;
using System.Text.RegularExpressions;
using System.Web.Script.Serialization;
using System.Windows.Forms;
using Microsoft.Win32;

[assembly: AssemblyTitle("PoB日本語化")]
[assembly: AssemblyDescription("Path of Building 日本語化ツール")]
[assembly: AssemblyProduct("pob-jp-hook")]
[assembly: AssemblyCompany("dnyr")]
[assembly: AssemblyCopyright("Copyright (c) 2026 dnyr")]
[assembly: AssemblyVersion("2.56.0.0")]
[assembly: AssemblyFileVersion("2.56.0.0")]

public sealed class PatchManifest
{
    public int version { get; set; }
    public string marker { get; set; }
    public string backupSuffix { get; set; }
    public string[] copyFiles { get; set; }
    public string[] generatedFiles { get; set; }
    public PatchDefinition[] patches { get; set; }
}

public sealed class PatchDefinition
{
    public string path { get; set; }
    public bool required { get; set; }
    public string label { get; set; }
    public string[] isPatchedIf { get; set; }
    public PatchOperation[] apply { get; set; }
    public PatchOperation[] unapply { get; set; }
}

public sealed class PatchOperation
{
    public string find { get; set; }
    public string replace { get; set; }
    public bool optional { get; set; }
}

static class PayloadCatalog
{
    const string Prefix = "payload.";
    static readonly Assembly CurrentAssembly = Assembly.GetExecutingAssembly();
    static readonly HashSet<string> Files = LoadFileNames();

    static HashSet<string> LoadFileNames()
    {
        var names = new HashSet<string>(StringComparer.Ordinal);
        using (Stream stream = CurrentAssembly.GetManifestResourceStream("payload.files"))
        {
            if (stream == null) throw new InvalidDataException("埋め込みファイル一覧がありません");
            using (var reader = new StreamReader(stream, new UTF8Encoding(false, true)))
            {
                string line;
                while ((line = reader.ReadLine()) != null)
                {
                    line = line.Trim();
                    if (line.Length == 0) continue;
                    if (Path.GetFileName(line) != line)
                        throw new InvalidDataException("不正な埋め込みファイル名: " + line);
                    if (!names.Add(line))
                        throw new InvalidDataException("重複した埋め込みファイル名: " + line);
                }
            }
        }
        return names;
    }

    public static IEnumerable<string> Names { get { return Files; } }

    public static bool Contains(string name)
    {
        return Files.Contains(name);
    }

    public static Stream Open(string name)
    {
        if (Path.GetFileName(name) != name || !Files.Contains(name))
            throw new FileNotFoundException("埋め込みファイルがありません", name);
        Stream stream = CurrentAssembly.GetManifestResourceStream(Prefix + name);
        if (stream == null)
            throw new InvalidDataException("埋め込みリソースが壊れています: " + name);
        return stream;
    }

    public static string ReadText(string name)
    {
        using (Stream stream = Open(name))
        using (var reader = new StreamReader(stream, new UTF8Encoding(false, true)))
            return reader.ReadToEnd();
    }

    public static IEnumerable<string> Match(string pattern)
    {
        string expression = "^" + Regex.Escape(pattern).Replace("\\*", ".*").Replace("\\?", ".") + "$";
        var regex = new Regex(expression, RegexOptions.CultureInvariant);
        return Files.Where(delegate(string name) { return regex.IsMatch(name); })
                    .OrderBy(delegate(string name) { return name; }, StringComparer.Ordinal);
    }

    public static void WriteFile(string name, string destination)
    {
        string directory = Path.GetDirectoryName(destination);
        if (!string.IsNullOrEmpty(directory)) Directory.CreateDirectory(directory);
        string temporary = destination + ".pobjp-" + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            using (Stream input = Open(name))
            using (var output = new FileStream(temporary, FileMode.CreateNew, FileAccess.Write, FileShare.None))
                input.CopyTo(output);
            if (File.Exists(destination))
            {
                try { File.Replace(temporary, destination, null); }
                catch (PlatformNotSupportedException)
                {
                    File.Copy(temporary, destination, true);
                    File.Delete(temporary);
                }
                catch (IOException)
                {
                    File.Copy(temporary, destination, true);
                    File.Delete(temporary);
                }
            }
            else
            {
                File.Move(temporary, destination);
            }
        }
        finally
        {
            if (File.Exists(temporary)) File.Delete(temporary);
        }
    }
}

public sealed class GameDictionaryData
{
    public int schema { get; set; }
    public string generatedAt { get; set; }
    public string source { get; set; }
    public Dictionary<string, string> exact { get; set; }
    public Dictionary<string, string> statmap { get; set; }
}

static class LocalGameDictionary
{
    const int MaxJsonChars = 32 * 1024 * 1024;
    const int ChunkSize = 6000;
    static readonly UTF8Encoding StrictUtf8 = new UTF8Encoding(false, true);

    static void ValidateMap(Dictionary<string, string> map, string name, bool requireFull)
    {
        if (map == null) throw new InvalidDataException(name + " がありません");
        if (map.Count > 250000 || (requireFull && map.Count < 1000))
            throw new InvalidDataException(name + " の件数が不正です: " + map.Count);
        foreach (KeyValuePair<string, string> item in map)
        {
            if (string.IsNullOrEmpty(item.Key) || item.Value == null)
                throw new InvalidDataException(name + " に空のキーまたはnull値があります");
            if (item.Key.Length > 65536 || item.Value.Length > 65536 ||
                item.Key.IndexOf('\0') >= 0 || item.Value.IndexOf('\0') >= 0)
                throw new InvalidDataException(name + " に不正な文字列があります");
            StrictUtf8.GetByteCount(item.Key);
            StrictUtf8.GetByteCount(item.Value);
        }
    }

    static string LuaQuote(string value)
    {
        var output = new StringBuilder(value.Length + 2);
        output.Append('"');
        foreach (char ch in value)
        {
            switch (ch)
            {
                case '\\': output.Append("\\\\"); break;
                case '"': output.Append("\\\""); break;
                case '\n': output.Append("\\n"); break;
                case '\r': output.Append("\\r"); break;
                case '\t': output.Append("\\t"); break;
                default:
                    if (ch < 0x20) output.Append("\\" + ((int)ch).ToString("D3"));
                    else output.Append(ch);
                    break;
            }
        }
        output.Append('"');
        return output.ToString();
    }

    static void AppendMap(StringBuilder output, string name, Dictionary<string, string> map)
    {
        KeyValuePair<string, string>[] entries = map.OrderBy(
            delegate(KeyValuePair<string, string> item) { return item.Key; },
            StringComparer.Ordinal).ToArray();
        for (int start = 0; start < entries.Length; start += ChunkSize)
        {
            output.Append("merge(").Append(name).Append(", (function()\n    return {\n");
            int end = Math.Min(start + ChunkSize, entries.Length);
            for (int index = start; index < end; index++)
                output.Append("        [").Append(LuaQuote(entries[index].Key)).Append("] = ")
                      .Append(LuaQuote(entries[index].Value)).Append(",\n");
            output.Append("    }\nend)())\n");
        }
    }

    static string ConvertJsonToLua(string json, bool requireFull, out GameDictionaryData data)
    {
        if (json == null || json.Length > MaxJsonChars || (requireFull && json.Length < 100000))
            throw new InvalidDataException("辞書JSONのサイズが不正です");
        var serializer = new JavaScriptSerializer
        {
            MaxJsonLength = MaxJsonChars,
            RecursionLimit = 100
        };
        data = serializer.Deserialize<GameDictionaryData>(json);
        if (data == null || data.schema != 2)
            throw new InvalidDataException("辞書JSONのスキーマが不正です");
        DateTimeOffset generated;
        if (string.IsNullOrWhiteSpace(data.generatedAt) ||
            !DateTimeOffset.TryParse(data.generatedAt, out generated))
            throw new InvalidDataException("辞書JSONの生成日時が不正です");
        ValidateMap(data.exact, "exact", requireFull);
        ValidateMap(data.statmap, "statmap", requireFull);

        var output = new StringBuilder(json.Length + 4096);
        output.Append("--[[\n    PoB-JPの検証済みJSONから生成したゲームデータ辞書。\n]]--\n")
              .Append("-- スキーマ: 2 (パッシブノードフレーバー)\n")
              .Append("-- 生成日時: ").Append(generated.ToUniversalTime().ToString("O")).Append("\n")
              .Append("local exact = {}\nlocal statmap = {}\n\n")
              .Append("local function merge(dst, src)\n    for k, v in pairs(src) do\n        dst[k] = v\n    end\nend\n");
        AppendMap(output, "exact", data.exact);
        AppendMap(output, "statmap", data.statmap);
        output.Append("return {\n    exact = exact,\n    statmap = statmap,\n}\n");
        return output.ToString();
    }

    public static bool TryImport(out string lua, out string description)
    {
        lua = null;
        description = null;
        string path = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "JPGameDict.json");
        if (!File.Exists(path))
        {
            description = "JPGameDict.jsonなし";
            return false;
        }
        try
        {
            var info = new FileInfo(path);
            if (info.Length > MaxJsonChars * 4L)
                throw new InvalidDataException("辞書JSONが大きすぎます");
            string json = File.ReadAllText(info.FullName, StrictUtf8);
            GameDictionaryData data;
            lua = ConvertJsonToLua(json, true, out data);
            description = data.generatedAt + " / " + (data.exact.Count + data.statmap.Count) +
                "件";
            return true;
        }
        catch (Exception ex)
        {
            description = ex.Message;
            return false;
        }
    }

    public static void SelfTest()
    {
        const string sample = "{\"schema\":2,\"generatedAt\":\"2026-01-01T00:00:00Z\",\"source\":\"test\",\"exact\":{\"A\":\"あ\"},\"statmap\":{\"B #\":\"び #\"}}";
        GameDictionaryData data;
        string lua = ConvertJsonToLua(sample, false, out data);
        if (lua.IndexOf("[\"A\"] = \"あ\"", StringComparison.Ordinal) < 0 ||
            lua.IndexOf("return {", StringComparison.Ordinal) < 0)
            throw new InvalidDataException("ゲーム辞書変換の自己テストに失敗しました");
    }

}

sealed class InstallerEngine
{
    static readonly UTF8Encoding Utf8NoBom = new UTF8Encoding(false, true);
    readonly PatchManifest manifest;
    readonly Action<string> log;

    public InstallerEngine(Action<string> logger)
    {
        log = logger ?? delegate { };
        manifest = new JavaScriptSerializer().Deserialize<PatchManifest>(
            PayloadCatalog.ReadText("patch_manifest.json"));
        if (manifest == null || manifest.version != 2 || manifest.patches == null ||
            manifest.copyFiles == null || manifest.generatedFiles == null)
            throw new InvalidDataException("パッチマニフェストの形式が不正です");
    }

    public void VerifyPayload()
    {
        foreach (string name in manifest.copyFiles)
            if (!PayloadCatalog.Contains(name)) throw new InvalidDataException("必要ファイルがありません: " + name);
        foreach (string pattern in manifest.generatedFiles)
            if (!PayloadCatalog.Match(pattern).Any()) throw new InvalidDataException("生成済みアセットがありません: " + pattern);
        if (!PayloadCatalog.Contains("THIRD-PARTY-NOTICES.txt"))
            throw new InvalidDataException("第三者ライセンス表示がありません");
        foreach (string name in PayloadCatalog.Names)
        {
            string lower = name.ToLowerInvariant();
            if (lower.EndsWith(".ps1") || lower == "python.exe" || lower.Contains("pillow"))
                throw new InvalidDataException("実行時依存が混入しています: " + name);
        }
        LocalGameDictionary.SelfTest();
    }

    static string ReadUtf8(string path)
    {
        return File.ReadAllText(path, Utf8NoBom).Replace("\r\n", "\n");
    }

    static void WriteUtf8(string path, string text)
    {
        string temporary = path + ".pobjp-" + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            File.WriteAllText(temporary, text, Utf8NoBom);
            if (File.Exists(path))
            {
                try { File.Replace(temporary, path, null); }
                catch (IOException)
                {
                    File.Copy(temporary, path, true);
                    File.Delete(temporary);
                }
            }
            else File.Move(temporary, path);
        }
        finally
        {
            if (File.Exists(temporary)) File.Delete(temporary);
        }
    }

    static string ApplyOperations(string text, PatchOperation[] operations, List<string> warnings)
    {
        if (operations == null) return text;
        foreach (PatchOperation operation in operations)
        {
            string find = operation.find ?? "";
            string replace = operation.replace ?? "";
            if (find.Length == 0) throw new InvalidDataException("空のパッチ検索文字列です");
            int index;
            if (replace.Length >= find.Length)
            {
                if (text.IndexOf(replace, StringComparison.Ordinal) >= 0) continue;
                index = text.IndexOf(find, StringComparison.Ordinal);
                if (index >= 0)
                    text = text.Substring(0, index) + replace + text.Substring(index + find.Length);
                else if (!operation.optional)
                    warnings.Add(find.Substring(0, Math.Min(40, find.Length)));
            }
            else
            {
                index = text.IndexOf(find, StringComparison.Ordinal);
                if (index >= 0)
                    text = text.Substring(0, index) + replace + text.Substring(index + find.Length);
                else if (text.IndexOf(replace, StringComparison.Ordinal) >= 0)
                    continue;
                else if (!operation.optional)
                    warnings.Add(find.Substring(0, Math.Min(40, find.Length)));
            }
        }
        return text;
    }

    static string ValidateTarget(string target)
    {
        if (string.IsNullOrWhiteSpace(target)) throw new ArgumentException("PoBフォルダを指定してください");
        string full = Path.GetFullPath(target.Trim().Trim('"'));
        if (!File.Exists(Path.Combine(full, "Launch.lua")))
            throw new DirectoryNotFoundException(full + " に Launch.lua がありません");
        return full;
    }

    static string TargetPath(string target, string relative)
    {
        if (string.IsNullOrEmpty(relative) || Path.IsPathRooted(relative))
            throw new InvalidDataException("不正なマニフェストパス: " + relative);
        string root = Path.GetFullPath(target).TrimEnd(Path.DirectorySeparatorChar) + Path.DirectorySeparatorChar;
        string result = Path.GetFullPath(Path.Combine(root, relative.Replace('/', Path.DirectorySeparatorChar)));
        if (!result.StartsWith(root, StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException("対象外への書き込みは拒否されました: " + relative);
        return result;
    }

    public void Install(string target)
    {
        target = ValidateTarget(target);
        VerifyPayload();
        foreach (PatchDefinition patch in manifest.patches)
        {
            string path = TargetPath(target, patch.path);
            if (!File.Exists(path))
            {
                if (patch.required) throw new FileNotFoundException(patch.path + " が見つかりません", path);
                log("警告: " + patch.path + " がないためスキップ");
                continue;
            }
            string text = ReadUtf8(path);
            bool already = patch.isPatchedIf != null && patch.isPatchedIf.Any(
                delegate(string marker) { return text.IndexOf(marker, StringComparison.Ordinal) >= 0; });
            var warnings = new List<string>();
            string updated = ApplyOperations(text, patch.apply, warnings);
            if (!string.Equals(updated, text, StringComparison.Ordinal))
            {
                if (!already) File.Copy(path, path + manifest.backupSuffix, true);
                WriteUtf8(path, updated);
                log(patch.path + ": " + patch.label + " を適用");
            }
            else if (already) log(patch.path + ": 適用済み");
            if (warnings.Count > 0) log("警告: " + patch.path + " のアンカーが見つかりません");
        }

        int copied = 0;
        foreach (string name in manifest.copyFiles)
        {
            PayloadCatalog.WriteFile(name, TargetPath(target, name));
            copied++;
        }
        foreach (string pattern in manifest.generatedFiles)
        {
            foreach (string name in PayloadCatalog.Match(pattern))
            {
                PayloadCatalog.WriteFile(name, TargetPath(target, name));
                copied++;
            }
        }
        log("ゲーム内辞書: ローカルJSONを確認中...");
        string importedLua;
        string description;
        if (LocalGameDictionary.TryImport(out importedLua, out description))
        {
            WriteUtf8(TargetPath(target, "JPGameDict.lua"), importedLua);
            log("ゲーム内辞書: JPGameDict.jsonを適用 (" + description + ")");
        }
        else
            log("ゲーム内辞書: 内蔵版を使用 (" + description + ")");
        log("翻訳ファイルと生成済みアセット " + copied + " 件を配置");
        log("");
        log("=== 完了！PoB を起動してください ===");
    }

    public void Uninstall(string target)
    {
        target = ValidateTarget(target);
        foreach (PatchDefinition patch in manifest.patches)
        {
            string path = TargetPath(target, patch.path);
            string backup = path + manifest.backupSuffix;
            if (File.Exists(backup))
            {
                File.Copy(backup, path, true);
                File.Delete(backup);
                log(patch.path + ": バックアップから復元");
            }
            else if (File.Exists(path))
            {
                string text = ReadUtf8(path);
                var warnings = new List<string>();
                string restored = ApplyOperations(text, patch.unapply, warnings);
                if (!string.Equals(restored, text, StringComparison.Ordinal))
                {
                    WriteUtf8(path, restored);
                    log(patch.path + ": 逆置換で復元");
                }
            }
        }
        foreach (string name in manifest.copyFiles)
        {
            string path = TargetPath(target, name);
            if (File.Exists(path)) File.Delete(path);
        }
        foreach (string pattern in manifest.generatedFiles)
        {
            foreach (string path in Directory.GetFiles(target, pattern, SearchOption.TopDirectoryOnly))
                File.Delete(path);
        }
        log("翻訳ファイルと生成アセットを削除");
        log("");
        log("=== アンインストール完了 ===");
    }

    public static IEnumerable<string> FindCandidates()
    {
        var roots = new List<string>();
        roots.Add(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData), "Path of Building Community"));
        roots.Add(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData), "Path of Building"));
        roots.Add(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Programs", "Path of Building Community"));
        roots.Add(@"C:\Path of Building Community");
        roots.Add(@"C:\Path of Building");
        AddRegistryLocations(roots, RegistryHive.CurrentUser, RegistryView.Default);
        AddRegistryLocations(roots, RegistryHive.LocalMachine, RegistryView.Registry64);
        AddRegistryLocations(roots, RegistryHive.LocalMachine, RegistryView.Registry32);

        var found = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (string raw in roots)
        {
            if (string.IsNullOrWhiteSpace(raw)) continue;
            try
            {
                string root = Path.GetFullPath(raw.Trim().Trim('"'));
                if (File.Exists(Path.Combine(root, "Launch.lua"))) found.Add(root);
                else
                {
                    string src = Path.Combine(root, "src");
                    if (File.Exists(Path.Combine(src, "Launch.lua"))) found.Add(src);
                }
            }
            catch { }
        }
        return found;
    }

    static void AddRegistryLocations(List<string> roots, RegistryHive hive, RegistryView view)
    {
        try
        {
            using (RegistryKey baseKey = RegistryKey.OpenBaseKey(hive, view))
            using (RegistryKey uninstall = baseKey.OpenSubKey(@"SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall"))
            {
                if (uninstall == null) return;
                foreach (string subName in uninstall.GetSubKeyNames())
                {
                    using (RegistryKey sub = uninstall.OpenSubKey(subName))
                    {
                        if (sub == null) continue;
                        string display = sub.GetValue("DisplayName") as string;
                        string location = sub.GetValue("InstallLocation") as string;
                        if (!string.IsNullOrEmpty(display) && display.StartsWith("Path of Building", StringComparison.OrdinalIgnoreCase) &&
                            !string.IsNullOrEmpty(location)) roots.Add(location);
                    }
                }
            }
        }
        catch { }
    }
}

static class InstallerWindow
{
    public static void Show()
    {
        var form = new Form();
        form.Text = "PoB 日本語化 インストーラ (pob-jp-hook)";
        form.ClientSize = new Size(620, 440);
        form.StartPosition = FormStartPosition.CenterScreen;
        form.FormBorderStyle = FormBorderStyle.FixedDialog;
        form.MaximizeBox = false;
        try { form.Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath); } catch { }

        var label = new Label { Text = "Path of Building のインストールフォルダ (Launch.lua があるフォルダ):", Left = 12, Top = 12, AutoSize = true };
        var pathBox = new TextBox { Left = 12, Top = 34, Width = 500 };
        var browse = new Button { Text = "参照...", Left = 520, Top = 32, Width = 85, Height = 27 };
        var status = new Label { Left = 12, Top = 67, Width = 590, Height = 20 };
        var install = new Button { Text = "インストール / 更新", Left = 12, Top = 94, Width = 210, Height = 36 };
        var uninstall = new Button { Text = "アンインストール", Left = 234, Top = 94, Width = 175, Height = 36 };
        var licenses = new Button { Text = "第三者ライセンス", Left = 421, Top = 94, Width = 184, Height = 36 };
        var logBox = new TextBox { Left = 12, Top = 143, Width = 593, Height = 282, Multiline = true, ScrollBars = ScrollBars.Vertical, ReadOnly = true, Font = new Font("MS Gothic", 9) };
        form.Controls.AddRange(new Control[] { label, pathBox, browse, status, install, uninstall, licenses, logBox });

        Action updateStatus = delegate
        {
            bool hasLaunch = false;
            bool hasHook = false;
            try
            {
                hasLaunch = File.Exists(Path.Combine(pathBox.Text, "Launch.lua"));
                hasHook = hasLaunch && File.Exists(Path.Combine(pathBox.Text, "JPHook.lua"));
            }
            catch { }
            if (hasLaunch)
            {
                status.Text = hasHook ? "状態: 日本語化 導入済み" : "状態: PoB を検出 (未導入)";
                status.ForeColor = hasHook ? Color.DarkGreen : Color.DarkBlue;
                install.Enabled = true;
                uninstall.Enabled = hasHook;
            }
            else
            {
                status.Text = "状態: フォルダに Launch.lua が見つかりません";
                status.ForeColor = Color.DarkRed;
                install.Enabled = false;
                uninstall.Enabled = false;
            }
        };

        Action<string> appendLog = delegate(string line)
        {
            logBox.AppendText(line + Environment.NewLine);
            Application.DoEvents();
        };
        var engine = new InstallerEngine(appendLog);
        pathBox.TextChanged += delegate { updateStatus(); };
        browse.Click += delegate
        {
            using (var dialog = new FolderBrowserDialog { Description = "Path of Building のフォルダを選択" })
                if (dialog.ShowDialog(form) == DialogResult.OK) pathBox.Text = dialog.SelectedPath;
        };
        install.Click += delegate
        {
            logBox.Clear(); install.Enabled = uninstall.Enabled = false;
            try { engine.Install(pathBox.Text); }
            catch (Exception ex) { appendLog("エラー: " + ex.Message); }
            finally { updateStatus(); }
        };
        uninstall.Click += delegate
        {
            if (MessageBox.Show(form, "日本語化を完全に解除します。よろしいですか?", "確認", MessageBoxButtons.YesNo, MessageBoxIcon.Question) != DialogResult.Yes) return;
            logBox.Clear(); install.Enabled = uninstall.Enabled = false;
            try { engine.Uninstall(pathBox.Text); }
            catch (Exception ex) { appendLog("エラー: " + ex.Message); }
            finally { updateStatus(); }
        };
        licenses.Click += delegate { ShowLicenses(form); };

        string first = InstallerEngine.FindCandidates().FirstOrDefault();
        if (first != null) pathBox.Text = first;
        updateStatus();
        appendLog("PoB のフォルダを確認して「インストール / 更新」を押してください。");
        form.ShowDialog();
        form.Dispose();
    }

    static void ShowLicenses(IWin32Window owner)
    {
        var dialog = new Form { Text = "第三者ライセンス", ClientSize = new Size(720, 520), StartPosition = FormStartPosition.CenterParent };
        string licenseText = PayloadCatalog.ReadText("THIRD-PARTY-NOTICES.txt")
            .Replace("\r\n", "\n").Replace("\r", "\n")
            .Replace("\n", Environment.NewLine);
        var text = new RichTextBox
        {
            Dock = DockStyle.Fill,
            ReadOnly = true,
            WordWrap = true,
            ScrollBars = RichTextBoxScrollBars.ForcedVertical,
            Font = new Font("Consolas", 9),
            BackColor = SystemColors.Window,
            Text = licenseText
        };
        dialog.Controls.Add(text);
        dialog.ShowDialog(owner);
        dialog.Dispose();
    }
}

static class Program
{
    [STAThread]
    static int Main(string[] args)
    {
        try
        {
            if (args.Length > 0 && string.Equals(args[0], "--verify-payload", StringComparison.OrdinalIgnoreCase))
            {
                new InstallerEngine(null).VerifyPayload();
                return 0;
            }
            if (args.Length == 2 && string.Equals(args[0], "--install", StringComparison.OrdinalIgnoreCase))
            {
                new InstallerEngine(null).Install(args[1]);
                return 0;
            }
            if (args.Length == 2 && string.Equals(args[0], "--uninstall", StringComparison.OrdinalIgnoreCase))
            {
                new InstallerEngine(null).Uninstall(args[1]);
                return 0;
            }
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            InstallerWindow.Show();
            return 0;
        }
        catch (Exception ex)
        {
            MessageBox.Show("セットアップの起動に失敗しました:\n" + ex.Message,
                "pob-jp-hook セットアップ", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
    }
}
