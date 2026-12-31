import numpy as np
import reflux


class Membrane(reflux.Unit):
    """A gas membrane, well mixed on both sides."""

    # How fast hydrogen, methane and carbon dioxide go through it, mol/(m2 s Pa).
    permeance = np.array([3.0e-8, 1.5e-10, 1.0e-8])

    def calculate(self, inlets, area, permeate_P):
        gas = inlets[0]
        feed = gas.molar_flows
        through = feed / 2  # a first guess at what goes through
        for _ in range(500):
            left = feed - through
            # Its own pressure drives each through, and draws some of it back.
            on = self.permeance * area * gas.P / left.sum()
            back = self.permeance * area * permeate_P / through.sum()
            new = feed * on / (1 + on + back)
            settled = np.all(abs(new - through) <= 1e-13 * feed)
            through = new
            if settled:
                break
        return [
            reflux.Outlet(through, T=gas.T, P=permeate_P),
            reflux.Outlet(feed - through, T=gas.T, P=gas.P),
        ]
