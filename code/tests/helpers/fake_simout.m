classdef fake_simout
%FAKE_SIMOUT  Stand-in for a Simulink.SimulationOutput of the threat link: get and who over the
%   logged signals V (a struct, one field per output), and the model's name in
%   SimulationMetadata.ModelInfo.ModelName. get of a name V lacks errors.
    properties
        V
        SimulationMetadata
    end
    methods
        function o = fake_simout(V, mdl)
            o.V = V;
            o.SimulationMetadata = struct('ModelInfo', struct('ModelName', mdl));
        end
        function n = who(o)
            n = fieldnames(o.V);
        end
        function x = get(o, name)
            x = o.V.(name);
        end
    end
end
