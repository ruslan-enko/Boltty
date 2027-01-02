# Third-Party Notices

Except where a file or a notice here states otherwise, everything in this repository is
licensed under the MIT License (`LICENSE`). What Boltty ships from others is below, with
each licence as its authors wrote it. This file and `LICENSE` are copied into
`Boltty.app/Contents/Resources/`, so every copy of the app carries them.

## Sounds

Boltty's interface sounds are its own: synthesized from sine waves by
`apps/macos/scripts/render-sounds.py` and covered by Boltty's licence.

The launch film's soundtrack (`first-run.mp4`) uses recordings of a piano and a woodblock from the
Versilian Community Sample Library, which its authors gave to the public domain (CC0 1.0).

Source: https://github.com/sgossner/VCSL

## FluidAudio (ported code)

Boltty runs the Supertonic-3 voice with its own Core ML code. Parts of it
(`apps/macos/Sources/Boltty/Services/LocalVoice/Supertonic/`) are ported from
FluidAudio by FluidInference, which is licensed under the Apache License, Version 2.0, and say so
in their headers.

> Licensed under the Apache License, Version 2.0 (the "License"); you may not
> use this file except in compliance with the License. You may obtain a copy of
> the License at https://www.apache.org/licenses/LICENSE-2.0
>
> Unless required by applicable law or agreed to in writing, software
> distributed under the License is distributed on an "AS IS" BASIS, WITHOUT
> WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. See the
> License for the specific language governing permissions and limitations under
> the License.

Source: https://github.com/FluidInference/FluidAudio

## Marks of model makers

The marks beside models' names (`apps/macos/Resources/ModelIcons/`) are trademarks of the companies
that make those models. Boltty shows them only to say whose model it is; none of those companies
endorses Boltty. The drawings are from Lobe Icons, MIT licence, Copyright (c) 2023 LobeHub, but for
Xiaomi's, which is from Simple Icons (CC0 1.0).

> Permission is hereby granted, free of charge, to any person obtaining a copy
> of this software and associated documentation files (the "Software"), to deal
> in the Software without restriction, including without limitation the rights
> to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
> copies of the Software, and to permit persons to whom the Software is
> furnished to do so, subject to the following conditions:
>
> The above copyright notice and this permission notice shall be included in all
> copies or substantial portions of the Software.
>
> THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
> IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
> FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
> AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
> LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
> OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
> SOFTWARE.

Source: https://github.com/lobehub/lobe-icons, https://github.com/simple-icons/simple-icons

## Models downloaded on request

These are not in the app. Boltty downloads one only when the person asks for it
in Settings, from the pinned revision named in `LocalVoiceCatalog.swift`, and
keeps it in `~/Library/Application Support/Boltty/Models`.

- **Supertonic-3** by Supertone Inc., as converted to Core ML by FluidInference
  (`FluidInference/supertonic-3-coreml` on Hugging Face). BigScience OpenRAIL-M;
  its `LICENSE`, with the use restrictions it carries, is downloaded with it.
- **Parakeet TDT 0.6B v3** by NVIDIA, as converted to Core ML by FluidInference.
  CC BY 4.0.
