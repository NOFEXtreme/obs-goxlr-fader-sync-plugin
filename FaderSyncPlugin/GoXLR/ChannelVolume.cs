namespace FaderSync.GoXLR;

internal static class ChannelVolume
{
    // Measured on GoXLR Full firmware 1.5.1.901. Gain is relative to level 255.
    private static ReadOnlySpan<ushort> GainTable =>
    [
           0,    0,    0,    0,    0,    0,    0,    0,    0,    1,    1,    1,    1,    1,    1,    1,
           1,    1,    1,    2,    2,    2,    2,    2,    2,    2,    3,    3,    3,    3,    3,    4,
           4,    4,    4,    5,    5,    5,    6,    6,    7,    7,    7,    8,    8,    9,    9,   10,
          11,   11,   12,   12,   13,   14,   15,   16,   16,   17,   18,   19,   20,   21,   23,   24,
          25,   26,   28,   29,   31,   32,   34,   35,   38,   39,   41,   43,   45,   47,   50,   52,
          54,   57,   59,   62,   65,   68,   71,   74,   77,   81,   84,   88,   92,   96,  100,  105,
         109,  114,  119,  122,  128,  133,  139,  145,  152,  155,  162,  169,  177,  181,  189,  197,
         201,  210,  219,  224,  234,  245,  250,  261,  273,  279,  291,  297,  311,  317,  331,  339,
         354,  362,  378,  386,  403,  412,  421,  439,  449,  469,  479,  490,  512,  523,  534,  546,
         570,  583,  595,  608,  635,  649,  663,  678,  693,  724,  739,  756,  772,  789,  806,  824,
         842,  861,  899,  918,  939,  959,  980, 1002, 1024, 1046, 1069, 1092, 1116, 1141, 1191, 1217,
        1244, 1271, 1299, 1327, 1357, 1386, 1417, 1448, 1479, 1512, 1579, 1613, 1649, 1685, 1722, 1759,
        1798, 1837, 1878, 1919, 1961, 2048, 2092, 2138, 2185, 2233, 2282, 2332, 2383, 2435, 2488, 2543,
        2599, 2714, 2773, 2834, 2896, 2959, 3024, 3090, 3158, 3227, 3298, 3370, 3444, 3596, 3675, 3756,
        3838, 3922, 4008, 4096, 4185, 4277, 4371, 4466, 4564, 4766, 4871, 4977, 5086, 5198, 5311, 5428,
        5547, 5668, 5792, 5919, 6049, 6316, 6455, 6596, 6741, 6888, 7039, 7193, 7351, 7512, 7676, 7844,
    ];

    public static float ToObsVolume(int level, double offsetMultiplier)
    {
        var gain = GainTable[level];
        return gain == 0 ? 0 : (float)(gain / 7844.0 * offsetMultiplier);
    }

    public static int ToGoXlrLevel(float volume, double offsetMultiplier, int currentLevel)
    {
        var first = 0;
        var last = GainTable.Length - 1;
        volume = Math.Clamp(volume, 0, ToObsVolume(last, offsetMultiplier));

        while (first < last)
        {
            var middle = (first + last) / 2;
            if (ToObsVolume(middle, offsetMultiplier) < volume) first = middle + 1;
            else last = middle;
        }

        double Error(int level) => Math.Abs((double)ToObsVolume(level, offsetMultiplier) - volume);

        var nearest = first > 0 && Error(first - 1) <= Error(first) ? first - 1 : first;
        if (Error(currentLevel) <= Error(nearest)) return currentLevel;

        // Move only to the nearest edge of a plateau with the same gain.
        var step = currentLevel < nearest ? -1 : 1;
        var gain = ToObsVolume(nearest, offsetMultiplier);
        while (nearest != currentLevel && ToObsVolume(nearest + step, offsetMultiplier) == gain)
            nearest += step;
        return nearest;
    }
}
