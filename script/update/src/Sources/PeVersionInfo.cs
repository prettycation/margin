#nullable enable

using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;

namespace Abyss.Checkver.Sources
{
    public sealed class PeVersionStrings
    {
        public string? FileVersion { get; set; }
        public string? ProductVersion { get; set; }
    }

    public static class PeVersionInfo
    {
        private const uint FixedFileInfoSignature = 0xFEEF04BD;
        private const uint ResourceIdVersion = 16;

        public static PeVersionStrings? Read(byte[] data)
        {
            if (data == null || data.Length < 0x40) return null;
            if (data[0] != 0x4D || data[1] != 0x5A) return null;

            var peOffset = ReadInt32(data, 0x3C);
            if (peOffset < 0 || peOffset > data.Length - 24) return null;
            if (data[peOffset] != 0x50 || data[peOffset + 1] != 0x45 ||
                data[peOffset + 2] != 0x00 || data[peOffset + 3] != 0x00) return null;

            var coffOffset = peOffset + 4;
            var numberOfSections = ReadUInt16(data, coffOffset + 2);
            var optionalHeaderSize = ReadUInt16(data, coffOffset + 16);
            var optionalOffset = coffOffset + 20;
            if (numberOfSections == 0 || optionalHeaderSize < 2 ||
                optionalOffset > data.Length - optionalHeaderSize) return null;

            var magic = ReadUInt16(data, optionalOffset);
            int dataDirectoryOffset;
            if (magic == 0x10B) dataDirectoryOffset = optionalOffset + 96;
            else if (magic == 0x20B) dataDirectoryOffset = optionalOffset + 112;
            else return null;

            if (dataDirectoryOffset > optionalOffset + optionalHeaderSize - 24) return null;
            var resourceRva = ReadUInt32(data, dataDirectoryOffset + 16);
            var resourceSize = ReadUInt32(data, dataDirectoryOffset + 20);
            if (resourceRva == 0 || resourceSize == 0) return null;

            var sectionTableOffset = optionalOffset + optionalHeaderSize;
            if ((long)sectionTableOffset + (long)numberOfSections * 40L > data.Length) return null;

            var resourceOffset = RvaToOffset(data, sectionTableOffset, numberOfSections, resourceRva);
            if (resourceOffset < 0) return null;

            var versionData = FindVersionResource(
                data,
                resourceOffset,
                resourceSize,
                sectionTableOffset,
                numberOfSections);
            if (versionData == null) return null;

            return ParseVersionInfo(versionData);
        }

        private static byte[]? FindVersionResource(
            byte[] data,
            int resourceBase,
            uint resourceSize,
            int sectionTableOffset,
            int numberOfSections)
        {
            if (resourceBase < 0 || resourceBase >= data.Length) return null;
            var resourceLimit = (int)Math.Min((long)data.Length, (long)resourceBase + resourceSize);
            if (resourceLimit < resourceBase + 16) return null;

            if (!TryGetDirectoryEntries(data, resourceBase, resourceLimit, 0, out var rootEntries, out var rootCount))
                return null;

            uint? typeDirectory = null;
            for (var i = 0; i < rootCount; i++)
            {
                var entryOffset = rootEntries + i * 8;
                var name = ReadUInt32(data, entryOffset);
                if ((name & 0x80000000U) != 0 || name != ResourceIdVersion) continue;
                var offsetToData = ReadUInt32(data, entryOffset + 4);
                if ((offsetToData & 0x80000000U) == 0) return null;
                typeDirectory = offsetToData & 0x7FFFFFFFU;
                break;
            }
            if (!typeDirectory.HasValue) return null;

            var directory = typeDirectory.Value;
            uint dataEntryRelative = 0;
            var foundDataEntry = false;
            for (var depth = 0; depth < 4; depth++)
            {
                if (!TryGetDirectoryEntries(data, resourceBase, resourceLimit, directory, out var entries, out var count) ||
                    count == 0)
                {
                    return null;
                }
                var offsetToData = ReadUInt32(data, entries + 4);
                if ((offsetToData & 0x80000000U) == 0)
                {
                    dataEntryRelative = offsetToData;
                    foundDataEntry = true;
                    break;
                }
                directory = offsetToData & 0x7FFFFFFFU;
            }
            if (!foundDataEntry) return null;

            long dataEntryOffset = (long)resourceBase + dataEntryRelative;
            if (dataEntryOffset < 0 || dataEntryOffset + 16 > resourceLimit) return null;
            var dataRva = ReadUInt32(data, (int)dataEntryOffset);
            var dataSize = ReadUInt32(data, (int)dataEntryOffset + 4);
            var dataOffset = RvaToOffset(data, sectionTableOffset, numberOfSections, dataRva);
            if (dataOffset < 0 || dataOffset >= data.Length || dataSize == 0) return null;

            var available = (int)Math.Min((long)dataSize, (long)data.Length - dataOffset);
            if (available < 6) return null;
            var result = new byte[available];
            Buffer.BlockCopy(data, dataOffset, result, 0, available);
            return result;
        }

        private static bool TryGetDirectoryEntries(
            byte[] data,
            int resourceBase,
            int resourceLimit,
            uint directoryRelative,
            out int entriesOffset,
            out int entryCount)
        {
            entriesOffset = 0;
            entryCount = 0;
            long directoryOffset = (long)resourceBase + directoryRelative;
            if (directoryOffset < 0 || directoryOffset + 16 > resourceLimit) return false;

            var namedCount = ReadUInt16(data, (int)directoryOffset + 12);
            var idCount = ReadUInt16(data, (int)directoryOffset + 14);
            long entriesStart = directoryOffset + 16;
            entryCount = namedCount + idCount;
            long entriesBytes = (long)entryCount * 8L;
            if (entriesStart + entriesBytes > resourceLimit) return false;

            entriesOffset = (int)entriesStart;
            return true;
        }

        private static int RvaToOffset(byte[] data, int sectionTableOffset, int numberOfSections, uint rva)
        {
            for (var i = 0; i < numberOfSections; i++)
            {
                var headerOffset = sectionTableOffset + i * 40;
                if (headerOffset < 0 || headerOffset + 40 > data.Length) return -1;

                var virtualSize = ReadUInt32(data, headerOffset + 8);
                var virtualAddress = ReadUInt32(data, headerOffset + 12);
                var rawSize = ReadUInt32(data, headerOffset + 16);
                var rawPointer = ReadUInt32(data, headerOffset + 20);

                var span = Math.Max((ulong)virtualSize, (ulong)rawSize);
                if (rva < virtualAddress || (ulong)rva >= (ulong)virtualAddress + span) continue;

                var delta = (ulong)rva - virtualAddress;
                if (delta >= Math.Max((ulong)rawSize, 1UL)) return -1;
                var fileOffset = (ulong)rawPointer + delta;
                if (fileOffset >= (ulong)data.Length) return -1;
                return (int)fileOffset;
            }
            return -1;
        }

        private static PeVersionStrings? ParseVersionInfo(byte[] data)
        {
            if (!TryReadBlock(data, 0, data.Length, out var root)) return null;
            if (!string.Equals(root.Key, "VS_VERSION_INFO", StringComparison.Ordinal)) return null;

            string? fixedFileVersion = null;
            string? fixedProductVersion = null;
            if (root.ValueBytes >= 52 && root.ValueOffset + 52 <= root.End &&
                ReadUInt32(data, root.ValueOffset) == FixedFileInfoSignature)
            {
                var fileMs = ReadUInt32(data, root.ValueOffset + 8);
                var fileLs = ReadUInt32(data, root.ValueOffset + 12);
                var productMs = ReadUInt32(data, root.ValueOffset + 16);
                var productLs = ReadUInt32(data, root.ValueOffset + 20);
                fixedFileVersion = FormatFixedVersion(fileMs, fileLs);
                fixedProductVersion = FormatFixedVersion(productMs, productLs);
            }

            var result = new PeVersionStrings();
            foreach (var child in ReadChildren(data, root))
            {
                if (!string.Equals(child.Key, "StringFileInfo", StringComparison.Ordinal)) continue;
                foreach (var table in ReadChildren(data, child))
                {
                    foreach (var entry in ReadChildren(data, table))
                    {
                        if (entry.Type != 1 || entry.ValueBytes <= 0) continue;
                        if (string.Equals(entry.Key, "FileVersion", StringComparison.OrdinalIgnoreCase))
                        {
                            if (string.IsNullOrWhiteSpace(result.FileVersion))
                                result.FileVersion = ReadStringValue(data, entry);
                        }
                        else if (string.Equals(entry.Key, "ProductVersion", StringComparison.OrdinalIgnoreCase))
                        {
                            if (string.IsNullOrWhiteSpace(result.ProductVersion))
                                result.ProductVersion = ReadStringValue(data, entry);
                        }
                    }
                }
            }

            if (string.IsNullOrWhiteSpace(result.FileVersion)) result.FileVersion = fixedFileVersion;
            if (string.IsNullOrWhiteSpace(result.ProductVersion)) result.ProductVersion = fixedProductVersion;
            if (string.IsNullOrWhiteSpace(result.FileVersion) &&
                string.IsNullOrWhiteSpace(result.ProductVersion)) return null;
            return result;
        }

        private sealed class VersionBlock
        {
            public int Start { get; set; }
            public int Length { get; set; }
            public int End { get; set; }
            public int Type { get; set; }
            public int ValueOffset { get; set; }
            public int ValueBytes { get; set; }
            public int ChildStart { get; set; }
            public string Key { get; set; } = string.Empty;
        }

        private static bool TryReadBlock(byte[] data, int start, int limit, out VersionBlock block)
        {
            block = new VersionBlock();
            if (start < 0 || start > limit - 6 || start > data.Length - 6) return false;

            var length = ReadUInt16(data, start);
            var valueLength = ReadUInt16(data, start + 2);
            var type = ReadUInt16(data, start + 4);
            if (length < 6 || (long)start + length > limit) return false;

            var end = start + length;
            var keyStart = start + 6;
            if (!TryReadUtf16Z(data, keyStart, end, out var key, out var afterKey)) return false;

            var valueOffset = start + Align4(afterKey - start);
            if (valueOffset < afterKey || valueOffset > end) return false;

            var valueBytes = type == 1 ? valueLength * 2 : valueLength;
            if (valueBytes < 0 || (long)valueOffset + valueBytes > end) return false;

            var valueEnd = valueOffset + valueBytes;
            var childStart = valueEnd;
            if (childStart < end) childStart = start + Align4(childStart - start);
            if (childStart > end) childStart = end;

            block = new VersionBlock
            {
                Start = start,
                Length = length,
                End = end,
                Type = type,
                ValueOffset = valueOffset,
                ValueBytes = valueBytes,
                ChildStart = childStart,
                Key = key
            };
            return true;
        }

        private static List<VersionBlock> ReadChildren(byte[] data, VersionBlock parent)
        {
            var result = new List<VersionBlock>();
            var position = parent.ChildStart;
            while (position >= 0 && position + 6 <= parent.End)
            {
                if (!TryReadBlock(data, position, parent.End, out var child)) break;
                result.Add(child);
                var next = child.Start + Align4(child.Length);
                if (next <= child.Start || next > parent.End) break;
                position = next;
            }
            return result;
        }

        private static bool TryReadUtf16Z(byte[] data, int start, int end, out string text, out int afterNull)
        {
            text = string.Empty;
            afterNull = start;
            if (start < 0 || start >= end) return false;

            var chars = new List<char>();
            var position = start;
            while (position + 2 <= end)
            {
                var value = (char)(data[position] | (data[position + 1] << 8));
                position += 2;
                if (value == '\0')
                {
                    text = new string(chars.ToArray());
                    afterNull = position;
                    return true;
                }
                chars.Add(value);
            }
            return false;
        }

        private static string ReadStringValue(byte[] data, VersionBlock entry)
        {
            var chars = new List<char>();
            var end = entry.ValueOffset + entry.ValueBytes;
            for (var position = entry.ValueOffset; position + 2 <= end; position += 2)
            {
                var value = (char)(data[position] | (data[position + 1] << 8));
                if (value == '\0') break;
                chars.Add(value);
            }
            return new string(chars.ToArray()).Trim();
        }

        private static string FormatFixedVersion(uint ms, uint ls)
        {
            return string.Format(
                CultureInfo.InvariantCulture,
                "{0}.{1}.{2}.{3}",
                (ms >> 16) & 0xFFFF,
                ms & 0xFFFF,
                (ls >> 16) & 0xFFFF,
                ls & 0xFFFF);
        }

        private static int Align4(int value)
        {
            return (value + 3) & ~3;
        }

        private static ushort ReadUInt16(byte[] data, int offset)
        {
            return (ushort)(data[offset] | (data[offset + 1] << 8));
        }

        private static uint ReadUInt32(byte[] data, int offset)
        {
            return (uint)(data[offset] |
                          (data[offset + 1] << 8) |
                          (data[offset + 2] << 16) |
                          (data[offset + 3] << 24));
        }

        private static int ReadInt32(byte[] data, int offset)
        {
            return (int)ReadUInt32(data, offset);
        }
    }
}
