// Setup.exe : pob-jp-hook 単一ファイル配布ランチャー
//
// 設計方針: 「利用者に渡すのは Setup.exe 1つだけ。exe を置いた場所には
// 一切ファイルを作らない」
//
//   1. ビルド時に app 一式 (Install-JP.ps1 / 翻訳データ / 生成スクリプト等)
//      を app.zip としてこの exe のリソースに埋め込む (/resource:app.zip)
//   2. 実行時、リソースを %TEMP%\pob-jp-hook-<GUID>\ へ展開
//   3. そこの Install-JP.ps1 をコンソール窓なしで起動し、終了まで待つ
//   4. 一時フォルダを丸ごと削除する
//
// インストール時に必要な Python ランタイムやフォント等も、
// Install-JP.ps1 側が %TEMP% に置いて使用後に削除する。
// 恒久的に残るのは PoB フォルダ内の翻訳ファイル (動作に必要) のみ。
using System;
using System.Diagnostics;
using System.Reflection;
using System.IO;
using System.IO.Compression;
using System.Reflection;
using System.Text;
using System.Windows.Forms;

[assembly: AssemblyTitle("PoB日本語化")]
[assembly: AssemblyDescription("Path of Building 日本語化ツール")]
[assembly: AssemblyProduct("pob-jp-hook")]
[assembly: AssemblyVersion("2.56.0.0")]
[assembly: AssemblyFileVersion("2.56.0.0")]

static class Launcher
{
    // 最小限のZIP展開 (格納方式 Stored/Deflate のみ対応)。
    // System.IO.Compression.ZipFile は .NET 4.5 以降のアセンブリ参照が要るため、
    // どのWindowsでも確実に動くよう中央ディレクトリを自前で読む実装にしている。
    static void ExtractZip(string zipPath, string destDir)
    {
        byte[] data = File.ReadAllBytes(zipPath);
        // End of Central Directory (EOCD) を末尾から探す
        int eocd = -1;
        for (int i = data.Length - 22; i >= 0 && i >= data.Length - 65557; i--)
        {
            if (data[i] == 0x50 && data[i + 1] == 0x4B && data[i + 2] == 0x05 && data[i + 3] == 0x06)
            {
                eocd = i;
                break;
            }
        }
        if (eocd < 0) throw new InvalidDataException("ZIP: EOCD が見つかりません");

        int entries = BitConverter.ToUInt16(data, eocd + 10);
        int cdOffset = BitConverter.ToInt32(data, eocd + 16);
        int pos = cdOffset;
        for (int n = 0; n < entries; n++)
        {
            if (BitConverter.ToUInt32(data, pos) != 0x02014B50)
                throw new InvalidDataException("ZIP: 中央ディレクトリが壊れています");
            int method = BitConverter.ToUInt16(data, pos + 10);
            int compSize = BitConverter.ToInt32(data, pos + 20);
            int nameLen = BitConverter.ToUInt16(data, pos + 28);
            int extraLen = BitConverter.ToUInt16(data, pos + 30);
            int commentLen = BitConverter.ToUInt16(data, pos + 32);
            int localOffset = BitConverter.ToInt32(data, pos + 42);
            string name = Encoding.UTF8.GetString(data, pos + 46, nameLen);
            pos += 46 + nameLen + extraLen + commentLen;

            if (name.EndsWith("/")) continue;
            // ローカルヘッダから実データ位置を求める (可変長フィールドの長さが違い得る)
            int lNameLen = BitConverter.ToUInt16(data, localOffset + 26);
            int lExtraLen = BitConverter.ToUInt16(data, localOffset + 28);
            int dataStart = localOffset + 30 + lNameLen + lExtraLen;

            string outPath = Path.Combine(destDir, name.Replace('/', Path.DirectorySeparatorChar));
            string dir = Path.GetDirectoryName(outPath);
            if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);

            using (var outFs = File.Create(outPath))
            {
                if (method == 0)
                {
                    outFs.Write(data, dataStart, compSize);
                }
                else if (method == 8)
                {
                    using (var ms = new MemoryStream(data, dataStart, compSize))
                    using (var ds = new DeflateStream(ms, CompressionMode.Decompress))
                    {
                        ds.CopyTo(outFs);
                    }
                }
                else
                {
                    throw new InvalidDataException("ZIP: 未対応の圧縮方式 " + method);
                }
            }
        }
    }

    [STAThread]
    static void Main()
    {
        string workDir = Path.Combine(
            Path.GetTempPath(), "pob-jp-hook-" + Guid.NewGuid().ToString("N").Substring(0, 8));
        try
        {
            // 埋め込まれた app.zip を一時フォルダへ展開
            Directory.CreateDirectory(workDir);
            string zipPath = Path.Combine(workDir, "app.zip");
            var asm = Assembly.GetExecutingAssembly();
            using (Stream res = asm.GetManifestResourceStream("app.zip"))
            {
                if (res == null)
                {
                    MessageBox.Show(
                        "インストーラのデータが見つかりません。\n" +
                        "ファイルが破損している可能性があります。ダウンロードし直してください。",
                        "pob-jp-hook セットアップ", MessageBoxButtons.OK, MessageBoxIcon.Error);
                    return;
                }
                using (var fs = File.Create(zipPath))
                {
                    res.CopyTo(fs);
                }
            }
            ExtractZip(zipPath, workDir);
            File.Delete(zipPath);

            string ps1 = Path.Combine(workDir, "Install-JP.ps1");
            if (!File.Exists(ps1))
            {
                MessageBox.Show("インストーラ本体を展開できませんでした。",
                    "pob-jp-hook セットアップ", MessageBoxButtons.OK, MessageBoxIcon.Error);
                return;
            }

            // GUIインストーラを起動し、終了まで待機 (待たないと後始末が先に走る)
            var psi = new ProcessStartInfo();
            psi.FileName = "powershell.exe";
            psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File \"" + ps1 + "\"";
            psi.UseShellExecute = false;
            psi.CreateNoWindow = true;
            psi.WorkingDirectory = workDir;
            using (Process p = Process.Start(psi))
            {
                p.WaitForExit();
            }
        }
        catch (Exception ex)
        {
            MessageBox.Show("セットアップの起動に失敗しました:\n" + ex.Message,
                "pob-jp-hook セットアップ", MessageBoxButtons.OK, MessageBoxIcon.Error);
        }
        finally
        {
            // 一時フォルダを完全に消す (exe の隣には何も残さない)
            try
            {
                if (Directory.Exists(workDir))
                {
                    Directory.Delete(workDir, true);
                }
            }
            catch { }
        }
    }
}
