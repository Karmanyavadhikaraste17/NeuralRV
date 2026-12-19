"""DS-CNN keyword-spotting model (Zhang et al., 'Hello Edge', 2017; MLPerf Tiny KWS reference
architecture, 'DS-CNN-S').  Input: 49 frames x 10 MFCC (1 s @ 16 kHz, 40 ms window, 20 ms hop).
Output: 12 classes (10 keywords + silence + unknown)."""
import torch
import torch.nn as nn

KEYWORDS = ["yes", "no", "up", "down", "left", "right", "on", "off", "stop", "go"]
CLASSES = ["_silence_", "_unknown_"] + KEYWORDS
N_FRAMES, N_MFCC = 49, 10


class DSBlock(nn.Module):
    def __init__(self, c):
        super().__init__()
        self.dw = nn.Conv2d(c, c, 3, padding=1, groups=c, bias=False)
        self.bn1 = nn.BatchNorm2d(c)
        self.pw = nn.Conv2d(c, c, 1, bias=False)
        self.bn2 = nn.BatchNorm2d(c)

    def forward(self, x):
        x = torch.relu(self.bn1(self.dw(x)))
        return torch.relu(self.bn2(self.pw(x)))


class DSCNN(nn.Module):
    def __init__(self, c=64, n_blocks=4, n_cls=len(CLASSES)):
        super().__init__()
        self.conv = nn.Conv2d(1, c, (10, 4), stride=2, padding=(5, 1), bias=False)
        self.bn = nn.BatchNorm2d(c)
        self.blocks = nn.Sequential(*[DSBlock(c) for _ in range(n_blocks)])
        self.drop = nn.Dropout(0.4)
        self.fc = nn.Linear(c, n_cls)

    def forward(self, x):            # x: (B, 1, 49, 10)
        x = torch.relu(self.bn(self.conv(x)))
        x = self.blocks(x)
        x = x.mean(dim=(2, 3))
        return self.fc(self.drop(x))
