"""What pyproject.toml can't say: a wheel of this package is for one operating
system and any Python 3 (M15 step 12). The library in reflux/_lib/ is a Windows
DLL or a Linux shared object, but it's called through ctypes, so it has nothing
to do with which Python loads it. Left alone, setuptools would see no extension
module and call the wheel one for every system."""

from setuptools import Distribution, setup
from setuptools.command.bdist_wheel import bdist_wheel


class WithLibrary(Distribution):
    def has_ext_modules(self):
        return True


class Wheel(bdist_wheel):
    def get_tag(self):
        return "py3", "none", super().get_tag()[2]


setup(distclass=WithLibrary, cmdclass={"bdist_wheel": Wheel})
