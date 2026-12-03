# Mo 68A Armbian Build

Mo 68A firmware build repository, based on Armbian upstream.

## Build host requirements

### Hardware

x86_64, 8 GB RAM, 50 GB free disk.

### Operating system

Ubuntu 22.04.

## Quick start

```bash
sudo apt install git git-lfs aria2
git lfs install

git clone https://github.com/inhandnet/mo68a-armbian
cd mo68a-armbian
./bootstrap.sh                 # downloads ~4 GB on first run

cd build
./compile.sh mo68a             # build image: Armbian-Mo68A_<x.y.z>_Mo68a_trixie_vendor_6.12.35_xfce_desktop.img.xz
```

The image, its checksum and a build manifest land in `build/output/images/`.

