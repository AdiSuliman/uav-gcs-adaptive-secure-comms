function s = antenna_spacing(p)
%ANTENNA_SPACING  Element spacing [wavelengths] of the UAV's line array: p.n_rx antennas over
%   the aperture p.ant_aperture_m [m] at p.carrier_freq [Hz]. Every change of p.n_rx sets
%   p.ant_spacing_wl from it, so the model and the idle-time records use one spacing.
s = p.ant_aperture_m / (3e8 / p.carrier_freq) / max(p.n_rx - 1, 1);
end
